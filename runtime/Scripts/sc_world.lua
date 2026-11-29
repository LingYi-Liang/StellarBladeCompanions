-- World.new{log, perf, clock?} creates a game-thread world cache.
-- world:get() returns a validated EVE context or nil and a diagnostic reason.
-- world:state() returns none, menu, paused, cinematic, or playable.
-- world:watchMaps(loop) attaches map invalidation and returns whether the hook registered.

local World = {}
World.__index = World

local EVE_PATH = "/Game/Art/Character/PC/CH_P_EVE_01/Blueprints/CH_P_EVE_01_Blueprint.CH_P_EVE_01_Blueprint_C"
local STATICS_PATH = "/Script/Engine.Default__GameplayStatics"
local RESOLVE_INTERVAL = 2
local ENGINE_INTERVAL = 10
local STATE_INTERVAL = 0.25
local MAP_HOOK_KEY = "__StellarCompanionsMapHook"

local function callable(fn)
    local kind = type(fn)
    return kind == "function" or kind == "userdata"
end

local function safe(fn, ...)
    if not callable(fn) then return nil end
    local ok, value = pcall(fn, ...)
    if ok then return value end
end

local function checkValid(object)
    return object:IsValid()
end

local function valid(object)
    return object ~= nil and safe(checkValid, object) == true
end

local function index(object, key)
    return object[key]
end

local function property(object, key)
    if valid(object) then return safe(index, object, key) end
end

local function invoke(object, method, ...)
    return object[method](object, ...)
end

local function call(object, method, ...)
    if valid(object) then return safe(invoke, object, method, ...) end
end

local function address(object)
    local value = call(object, "GetAddress")
    if type(value) == "number" and value > 0 then return tostring(value) end
    if type(value) == "string" and value ~= "" then return value end
end

local function firstPlayer(players)
    -- TArray userdata must be valid and nonempty before indexing.
    if (type(players) == "table" or valid(players)) and #players > 0 then
        return players[1]
    end
end

local function viewportController(world)
    local instance = property(world, "OwningGameInstance")
    local player = safe(firstPlayer, property(instance, "LocalPlayers"))
    return property(player, "PlayerController")
end

local function describe(world, engine, viewport)
    local key = address(world)
    local name = call(world, "GetFullName")
    if not key or type(name) ~= "string" or name == "" then return nil end
    local path = name:match("%S+$") or name
    return {
        engine = engine, viewport = viewport, world = world, worldName = name, worldKey = key,
        map = path:match("/([^/.]+)%.[^/]+$") or path:match("([^/]+)$") or path,
        lobby = path:find("/Game/Lobby/", 1, true) ~= nil,
    }
end

function World.new(options)
    return setmetatable({
        log = options.log,
        clock = options.clock or os.clock,
        nextResolve = -math.huge,
        nextEngine = -math.huge,
        nextController = -math.huge,
        nextStatics = -math.huge,
        nextProbe = -math.huge,
        nextState = -math.huge,
        cachedState = "none",
        reason = "world_unavailable",
    }, World)
end

function World:watchMaps(loop)
    if self.mapHookAttached then return true end
    if not callable(RegisterLoadMapPostHook) then return false end

    local dispatcher = rawget(_G, MAP_HOOK_KEY)
    if not dispatcher then
        -- The dedicated UE4SS hook returns no unregister ID. Reuse one native
        -- registration within this Lua state and detach its owner on reload.
        dispatcher = {}
        local registered, result = pcall(RegisterLoadMapPostHook, function()
            local owner = dispatcher.owner
            if owner then owner.mapChanged = true end
        end)
        if not registered or result == false then return false end
        rawset(_G, MAP_HOOK_KEY, dispatcher)
    end

    dispatcher.owner = self
    self.mapHookAttached = true
    loop:ownCleanup(function()
        if dispatcher.owner == self then dispatcher.owner = nil end
        self.mapHookAttached = false
    end)
    return true
end

local function isEve(self, pawn)
    if valid(self.eveClass) then return call(pawn, "IsA", self.eveClass) == true end

    -- Resolve the already loaded class from the pawn's hierarchy. The
    -- blueprint can be absent at startup, so avoid looking it up by path.
    local class = call(pawn, "GetClass")
    for _ = 1, 64 do
        if not valid(class) then return false end
        local name = call(class, "GetFullName")
        if type(name) == "string" and name:match("%S+$") == EVE_PATH then
            self.eveClass = class
            return true
        end
        class = call(class, "GetSuperStruct")
    end
    return false
end

local function accept(self, scene, controller, route, now, viewportWorld)
    if not valid(controller) then return nil, "controller_unavailable" end
    local pawn = call(controller, "K2_GetPawn")
    local pawnKey = address(pawn)
    if not pawnKey then return nil, "pawn_unavailable" end
    if not isEve(self, pawn) then return nil, "eve_unavailable" end
    if route == "controller_scan" and address(call(pawn, "GetWorld")) ~= scene.worldKey then
        return nil, "pawn_world_mismatch"
    end

    scene.controller, scene.pawn = controller, pawn
    self.context, self.scene = scene, scene
    self.pawnKey = pawnKey
    self.viewportWorld = viewportWorld
    self.nextProbe = now + RESOLVE_INTERVAL
    self.reason = nil
    if self.log then self.log:write("world_context_route", "World context resolved via " .. route) end
    return scene
end

local function resolve(self, now)
    self.nextResolve = now + RESOLVE_INTERVAL
    if not valid(self.engine) then
        self.engine = nil
        if now >= self.nextEngine then
            self.nextEngine = now + ENGINE_INTERVAL
            -- These two object-array scans are used only during throttled resolution.
            local engine = safe(FindFirstOf, "GameEngine")
            if valid(engine) then self.engine = engine end
        end
    end

    local viewport = property(self.engine, "GameViewport")
    if not valid(viewport) then viewport = nil end
    local scene = describe(property(viewport, "World"), self.engine, viewport)
    self.scene = scene
    local reason = "world_unavailable"
    if scene then
        local context
        context, reason = accept(self, scene, viewportController(scene.world), "viewport", now, true)
        if context then return context end
    end

    -- A controller scan walks the whole object array (tens of milliseconds). It can
    -- only help when the viewport chain yields no world or no controller; a found
    -- controller without EVE (lobby, possessed cutscene pawn) is the same one.
    local scan = scene == nil or (reason == "controller_unavailable" and not scene.lobby)
    if scan and now >= self.nextController then
        self.nextController = now + RESOLVE_INTERVAL
        local controller = safe(FindFirstOf, "SBPlayerController")
        if valid(controller) and call(controller, "IsLocalPlayerController") ~= false then
            local fallbackWorld = call(controller, "GetWorld")
            local fallbackScene = scene
            if not fallbackScene then
                fallbackScene = describe(fallbackWorld, self.engine, viewport)
            end
            if fallbackScene and address(fallbackWorld) == fallbackScene.worldKey then
                self.scene = fallbackScene
                local context
                context, reason = accept(self, fallbackScene, controller, "controller_scan", now, scene ~= nil)
                if context then return context end
            end
        end
    end

    self.reason = reason
    return nil, reason
end

local function contextValid(context)
    return valid(context.world) and valid(context.controller) and valid(context.pawn)
        and (context.engine == nil or valid(context.engine))
        and (context.viewport == nil or valid(context.viewport))
end

local function probe(self, context, now)
    if now < self.nextProbe then return true end
    self.nextProbe = now + RESOLVE_INTERVAL
    -- Detect travel even if the dedicated hook is unavailable or fails to fire
    -- on this UE4SS build. A possessed pawn can also change while the old one is valid.
    local current
    if self.viewportWorld then
        current = property(context.viewport, "World")
    else
        current = call(context.controller, "GetWorld")
    end
    return address(current) == context.worldKey
        and address(call(context.controller, "K2_GetPawn")) == self.pawnKey
end

function World:get()
    local now = self.clock()
    if self.mapChanged then
        self.mapChanged = false
        self.context, self.scene = nil, nil
        self.cachedState = "none"
        self.nextResolve = now
        self.nextController = math.max(self.nextController, now + RESOLVE_INTERVAL)
        self.reason = "map_changed"
    end

    local context = self.context
    if context then
        if contextValid(context) and probe(self, context, now) then return context end
        self.context, self.scene = nil, nil
        self.cachedState = "none"
        self.reason = "context_invalid"
    end
    if now >= self.nextResolve then return resolve(self, now) end
    return nil, self.reason
end

local function computeState(self, now)
    local context = self:get()
    local scene = self.scene
    if scene and scene.lobby and valid(scene.world) then return "menu" end
    if not context then return "none" end

    if not valid(self.gameplayStatics) and now >= self.nextStatics then
        self.nextStatics = now + RESOLVE_INTERVAL
        -- The validated world and pawn already use this native Engine package.
        self.gameplayStatics = safe(StaticFindObject, STATICS_PATH)
    end

    local paused = call(self.gameplayStatics, "IsGamePaused", context.pawn)
    if paused == true then return "paused" end
    local attached = call(context.pawn, "IsAttachedToLevelSequenceWithoutPlayable")
    local eventMoving = call(context.pawn, "IsEventMoving")
    local inputIgnored = call(context.controller, "IsMoveInputIgnored")
    if attached == true or eventMoving == true or inputIgnored == true then return "cinematic" end
    if paused == false and attached == false and eventMoving == false and inputIgnored == false then
        return "playable"
    end
    return "none"
end

function World:state()
    local now = self.clock()
    if now >= self.nextState then
        self.nextState = now + STATE_INTERVAL
        self.cachedState = computeState(self, now)
    end
    if self.mapChanged then return "none" end
    return self.cachedState
end

return World
