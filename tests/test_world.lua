package.path = "runtime/Scripts/?.lua;" .. package.path
local World = require("sc_world")

local EVE_PATH = "/Game/Art/Character/PC/CH_P_EVE_01/Blueprints/CH_P_EVE_01_Blueprint.CH_P_EVE_01_Blueprint_C"
local unsafeAccesses = 0
local nextAddress = 123

local function object(name, fields)
    local obj = { alive = true, name = name, fields = fields or {}, reads = {}, faults = {} }
    local address = nextAddress
    nextAddress = nextAddress + 1
    obj.fields.GetFullName = function() return name end
    obj.fields.GetAddress = function() return address end
    obj.fields.IsValid = function(self) return self.alive end
    return setmetatable(obj, {
        __index = function(self, key)
            self.reads[key] = (self.reads[key] or 0) + 1
            if key ~= "IsValid" and not self.alive then
                unsafeAccesses = unsafeAccesses + 1
                error("invalid object: " .. name)
            end
            if self.faults[key] then error("reflection failure: " .. key) end
            return self.fields[key]
        end,
    })
end

local function fixture(options)
    options = options or {}
    local f = { now = 0, engineScans = 0, controllerScans = 0, staticsLookups = 0, logs = {} }
    f.eve = object("BlueprintGeneratedClass " .. EVE_PATH)
    f.subclass = object("BlueprintGeneratedClass /Game/EveVariant.EveVariant_C", {
        GetSuperStruct = function() return f.eve end,
    })
    function f.level(map, lobby)
        local level = { paused = false, attached = false, moving = false, ignored = false }
        local path = lobby and "/Game/Lobby/" or "/Game/Art/BG/WorldMap/Level_P/"
        level.world = object("World " .. path .. map .. "." .. map)
        level.pawn = object("EVE", {
            GetClass = function() return f.subclass end,
            IsA = function(_, class) return class == f.eve end,
            GetWorld = function() return level.world end,
            IsAttachedToLevelSequenceWithoutPlayable = function() return level.attached end,
            IsEventMoving = function() return level.moving end,
        })
        level.controller = object("Controller", {
            K2_GetPawn = function() return level.pawn end,
            GetWorld = function() return level.world end,
            IsMoveInputIgnored = function() return level.ignored end,
            IsLocalPlayerController = function() return true end,
        })
        level.player = object("LocalPlayer", { PlayerController = level.controller })
        level.instance = object("GameInstance", { LocalPlayers = { level.player } })
        level.world.fields.OwningGameInstance = level.instance
        return level
    end
    f.active = f.level(options.map or "F02", options.lobby)
    f.viewport = object("Viewport", { World = f.active.world })
    f.engine = object("Engine", { GameViewport = f.viewport })
    f.statics = object("GameplayStatics", {
        IsGamePaused = function(_, pawn)
            assert(pawn == f.active.pawn)
            return f.active.paused
        end,
    })
    function f.travel(level)
        f.active = level
        f.viewport.fields.World = level.world
    end
    FindFirstOf = function(class)
        if class == "GameEngine" then
            f.engineScans = f.engineScans + 1
            return f.engine
        end
        assert(class == "SBPlayerController")
        f.controllerScans = f.controllerScans + 1
        return f.active.controller
    end
    StaticFindObject = function(path)
        assert(path == "/Script/Engine.Default__GameplayStatics")
        f.staticsLookups = f.staticsLookups + 1
        return f.statics
    end
    function f.newCache()
        return World.new({
            clock = function() return f.now end,
            log = { write = function(_, key, message) f.logs[key] = message end },
        })
    end
    f.cache = f.newCache()
    return f
end

do
    local f = fixture()
    local context = assert(f.cache:get())
    assert(context.engine == f.engine and context.viewport == f.viewport)
    assert(context.world == f.active.world and context.controller == f.active.controller)
    assert(context.pawn == f.active.pawn and context.map == "F02" and context.lobby == false)
    assert(context.worldName == f.active.world.name and context.worldKey == tostring(f.active.world:GetAddress()))
    assert(f.logs.world_context_route:match("viewport"))
    local controllerReads = f.active.controller.reads.K2_GetPawn
    local worldReads = f.viewport.reads.World
    for tick = 1, 19 do
        f.now = tick / 10
        assert(f.cache:get() == context)
    end
    assert(f.engineScans == 1 and f.controllerScans == 0)
    assert(f.viewport.reads.World == worldReads and f.active.controller.reads.K2_GetPawn == controllerReads)
    assert(f.active.pawn.reads.GetClass == 1)
end

do
    local f = fixture()
    f.engine.alive = false
    f.active.controller.alive = false
    local context, reason = f.cache:get()
    assert(context == nil and reason == "world_unavailable")
    f.now = 1.99
    assert(f.cache:get() == nil)
    assert(f.engineScans == 1 and f.controllerScans == 1)
    f.now = 2
    assert(f.cache:get() == nil)
    assert(f.engineScans == 1 and f.controllerScans == 2)
    f.now = 10
    assert(f.cache:get() == nil)
    assert(f.engineScans == 2 and f.controllerScans == 3)
    f.now = 12
    f.active.controller.alive = true
    local fallback = assert(f.cache:get())
    assert(fallback.engine == nil and fallback.pawn == f.active.pawn)
    assert(f.logs.world_context_route:match("controller_scan"))
    f.active.controller.alive = false
    f.now = 13
    assert(f.cache:get() == nil)
    assert(f.engineScans == 2 and f.controllerScans == 4)
end

do
    local f = fixture()
    local oldPawn = assert(f.cache:get()).pawn
    f.active.pawn = f.level("F02").pawn
    oldPawn.alive = false
    f.now = 1
    assert(f.cache:get() == nil)
    assert(f.controllerScans == 0)
    f.now = 2
    assert(f.cache:get().pawn == f.active.pawn)
    assert(f.active.pawn.reads.GetClass == nil and f.active.pawn.reads.IsA == 1)
end

do
    local f = fixture()
    assert(f.cache:state() == "playable")
    f.active.paused = true
    f.now = 0.249
    assert(f.cache:state() == "playable")
    assert(f.statics.reads.IsGamePaused == 1)
    f.now = 0.25
    assert(f.cache:state() == "paused")
    assert(f.statics.reads.IsGamePaused == 2)
    assert(f.staticsLookups == 1)
    f.active.paused, f.active.attached = false, true
    f.now = 0.50
    assert(f.cache:state() == "cinematic")
    f.active.attached, f.active.moving = false, true
    f.now = 0.75
    assert(f.cache:state() == "cinematic")
    f.active.moving, f.active.ignored = false, true
    f.now = 1
    assert(f.cache:state() == "cinematic")
    f.active.ignored = false
    local failures = {
        {f.statics, "IsGamePaused"},
        {f.active.pawn, "IsAttachedToLevelSequenceWithoutPlayable"},
        {f.active.pawn, "IsEventMoving"},
        {f.active.controller, "IsMoveInputIgnored"},
    }
    for _, failure in ipairs(failures) do
        local owner, method = failure[1], failure[2]
        owner.faults[method] = true
        f.now = f.now + 0.25
        assert(f.cache:state() == "none", method)
        owner.faults[method] = nil
    end
    f.statics.faults.IsGamePaused = true
    f.active.pawn.faults.IsAttachedToLevelSequenceWithoutPlayable = true
    f.active.moving = true
    f.now = f.now + 0.25
    assert(f.cache:state() == "cinematic")
end

do
    local f = fixture({map = "Lobby", lobby = true})
    local context = assert(f.cache:get())
    assert(context.lobby and context.map == "Lobby" and f.cache:state() == "menu")
    assert(f.staticsLookups == 0)
    f.active.pawn.alive = false
    f.now = 2
    assert(f.cache:get() == nil and f.cache:state() == "menu")
end

do
    local f = fixture()
    for _, link in ipairs({"GameViewport", "World", "OwningGameInstance", "LocalPlayers", "PlayerController"}) do
        local owner = ({
            GameViewport = f.engine,
            World = f.viewport,
            OwningGameInstance = f.active.world,
            LocalPlayers = f.active.instance,
            PlayerController = f.active.player,
        })[link]
        owner.faults[link] = true
        local cache = f.newCache()
        assert(cache:get().pawn == f.active.pawn)
        local scans = f.controllerScans
        f.now = f.now + 2
        assert(cache:get().pawn == f.active.pawn)
        assert(f.controllerScans == scans)
        owner.faults[link] = nil
    end
    f.active.instance.fields.LocalPlayers = {}
    assert(f.newCache():get().pawn == f.active.pawn)

    f.active.controller.faults.K2_GetPawn = true
    local context, reason = f.newCache():get()
    assert(context == nil and reason == "pawn_unavailable")
    f.active.controller.faults.K2_GetPawn = nil
    f.active.pawn.fields.GetClass = function()
        return object("BlueprintGeneratedClass /Game/Other/CH_P_EVE_01_Blueprint.CH_P_EVE_01_Blueprint_C")
    end
    context, reason = f.newCache():get()
    assert(context == nil and reason == "eve_unavailable")
end

do
    local f = fixture()
    RegisterLoadMapPostHook = function() error("hook unavailable") end
    assert(not f.cache:watchMaps({}))
    RegisterLoadMapPostHook = nil
end

do
    local f = fixture()
    local nativeCallback, registrationCount
    registrationCount = 0
    RegisterLoadMapPostHook = function(callback)
        nativeCallback = callback
        registrationCount = registrationCount + 1
    end
    local cleanups = {}
    local loop = { ownCleanup = function(_, fn) cleanups[#cleanups + 1] = fn end }
    local cache = f.cache
    assert(cache:watchMaps(loop) and cache:watchMaps(loop))
    local beforeTravel = assert(cache:get())
    f.now = 0.1
    f.travel(f.level("G03"))
    assert(nativeCallback() == nil)
    assert(cache:get().map == "G03" and cache:get() ~= beforeTravel)
    assert(beforeTravel.world.alive and f.engineScans == 1 and f.controllerScans == 0)

    cleanups[1]()
    local reloaded = f.newCache()
    assert(reloaded:watchMaps(loop) and registrationCount == 1)
    assert(reloaded:get().map == "G03")
    f.now = 0.2
    f.travel(f.level("F02"))
    nativeCallback()
    assert(reloaded:get().map == "F02" and cache:get().map == "G03")
    cleanups[2]()
    RegisterLoadMapPostHook = nil
end

do
    local f = fixture()
    assert(not f.cache:watchMaps({}))
    local beforeTravel = assert(f.cache:get())
    f.travel(f.level("G03"))
    f.now = 1.99
    assert(f.cache:get() == beforeTravel)
    f.now = 2
    assert(f.cache:get().map == "G03" and beforeTravel.world.alive)
    assert(f.engineScans == 1 and f.controllerScans == 0)
end

do
    local f = fixture()
    local previousPawn = assert(f.cache:get()).pawn
    f.active.pawn = f.level("F02").pawn
    f.now = 2
    assert(f.cache:get().pawn == f.active.pawn and previousPawn.alive)
    assert(f.controllerScans == 0)

    f.active.player.fields.PlayerController = nil
    f.active.pawn.fields.GetWorld = function() return f.level("OldMap").world end
    local context, reason = f.newCache():get()
    assert(context == nil and reason == "pawn_world_mismatch")
end

do
    -- The title menu has a controller but no EVE. Resolving it must never scan
    -- the object array, with or without a controller in the viewport chain.
    local f = fixture({map = "Lobby", lobby = true})
    f.active.controller.fields.K2_GetPawn = function() return nil end
    for tick = 0, 100 do
        f.now = tick / 10
        assert(f.cache:get() == nil and f.cache:state() == "menu")
    end
    f.active.player.fields.PlayerController = nil
    for tick = 101, 200 do
        f.now = tick / 10
        assert(f.cache:get() == nil and f.cache:state() == "menu")
    end
    assert(f.controllerScans == 0)
end

do
    -- A viewport controller that possesses another pawn is the only local
    -- controller, so a scan cannot find EVE either.
    local f = fixture()
    assert(f.cache:get())
    local otherClass = object("BlueprintGeneratedClass /Game/Other/Other.Other_C")
    local other = object("CutscenePawn", {
        GetClass = function() return otherClass end,
        IsA = function() return false end,
    })
    f.active.controller.fields.K2_GetPawn = function() return other end
    for tick = 1, 100 do
        f.now = tick / 10
        assert(f.cache:get() == nil or tick < 20)
    end
    assert(f.controllerScans == 0 and select(2, f.cache:get()) == "eve_unavailable")
    -- Without a controller in the viewport chain, scans stay at one per two seconds.
    f.active.player.fields.PlayerController = nil
    for tick = 101, 200 do
        f.now = tick / 10
        assert(f.cache:get() == nil)
    end
    assert(f.controllerScans == 5)
end

assert(unsafeAccesses == 0)
print("sc_world passed")
