-- Native companion access and navigation. Object scans and asset resolution are
-- called by the manager only for a spawn or startup recovery.
-- resolveClass(def, allowLoad) returns true for an available class, nil otherwise.
-- watchSpawn(def) opens a notification buffer; finishSpawn(def, buffer) closes it.
-- moveToActor(actor, goal, radius) and moveStatus(actor) return native codes.
-- moveToPoint(actor, point) on the adapter instance and stopMove(actor) return true on call success.
-- runningSkill(actor) is true while a skill plays (nil when unavailable).
-- runSpeed(actor) returns the instance field and, as its third result, the movement component.
-- setRunSpeed(actor, value) and setComponentRunSpeed(component, value) return verified readback.
-- All follow adapters return nil and a reason on failure. Forget the cached controller when disowning an actor.
local Actor = {}
Actor.__index = Actor
Actor.tagPrefix = "StellarCompanions:"

local NAVIGATION = "/Script/NavigationSystem.Default__NavigationSystemV1"
local AI_HELPER = "/Script/AIModule.Default__AIBlueprintHelperLibrary"
local EXTENT = {X = 80, Y = 80, Z = 300}
local STATION_EXTENT = {X = 150, Y = 150, Z = 400}
local CONTROLLER_RETRY = 2
local controllers = setmetatable({}, {__mode = "k"})

local function invoke(object, name, ...)
    return object[name](object, ...)
end

function Actor.valid(object)
    if object == nil then return false end
    local ok, result = pcall(invoke, object, "IsValid")
    return ok and result == true
end

function Actor.invoke(object, name, ...)
    if not Actor.valid(object) then return false end
    return pcall(invoke, object, name, ...)
end

function Actor.call(object, name, ...)
    local ok, result = Actor.invoke(object, name, ...)
    if ok then return result end
end

local function index(object, name)
    return object[name]
end

function Actor.get(object, name)
    if not Actor.valid(object) then return nil end
    local ok, value = pcall(index, object, name)
    if ok then return value end
end

local function address(object)
    local value = Actor.call(object, "GetAddress")
    if type(value) == "number" and value > 0 or type(value) == "string" and value ~= "" then
        return tostring(value)
    end
end
Actor.address = address

function Actor.inWorld(object, ctx)
    return address(Actor.call(object, "GetWorld")) == ctx.worldKey
end

local function finite(value)
    return type(value) == "number" and value > -math.huge and value < math.huge
end

local function components(value)
    return value.X, value.Y, value.Z
end

local function vector(value)
    local ok, x, y, z = pcall(components, value)
    if ok and finite(x) and finite(y) and finite(z) then
        return {X = x, Y = y, Z = z}
    end
end

function Actor.position(object)
    return vector(Actor.call(object, "K2_GetActorLocation"))
end

function Actor.hidden(object)
    local hidden = Actor.get(object, "bHidden")
    return hidden == true or hidden == 1
end

function Actor.distance2(a, b)
    return (a.X - b.X)^2 + (a.Y - b.Y)^2 + (a.Z - b.Z)^2
end

function Actor.speed2(object)
    local velocity = Actor.velocity(object)
    if velocity then return velocity.X^2 + velocity.Y^2 end
end

function Actor.velocity(object)
    local result = vector(Actor.call(object, "GetVelocity"))
    if not result then return nil, "velocity_unavailable" end
    return result
end

function Actor.lastMoveType(object)
    local result = Actor.call(object, "GetLastMoveType")
    if not finite(result) then return nil, "move_type_unavailable" end
    return result
end

-- passThrough(companion, eve, on): both root components ignore the other actor when
-- moving (UPrimitiveComponent::IgnoreActorWhenMoving). World and enemy collision stay.
function Actor.passThrough(object, other, on)
    local own = Actor.call(object, "K2_GetRootComponent")
    local theirs = Actor.call(other, "K2_GetRootComponent")
    if not Actor.valid(own) or not Actor.valid(theirs) then return nil, "pass_through_unavailable" end
    local first = Actor.invoke(own, "IgnoreActorWhenMoving", other, on == true)
    local second = Actor.invoke(theirs, "IgnoreActorWhenMoving", object, on == true)
    if not first or not second then return nil, "pass_through_failed" end
    return true
end

function Actor.runningSkill(object)
    local result = Actor.call(object, "IsRunningSkill")
    if result == nil then return nil, "skill_state_unavailable" end
    return result == true
end

function Actor.controlYaw(controller)
    local rotation = Actor.call(controller, "GetControlRotation")
    local ok, yaw = pcall(index, rotation, "Yaw")
    if not ok or not finite(yaw) then return nil, "control_yaw_unavailable" end
    return yaw
end

function Actor.new(env, roster, spawnWatchers, classes)
    return setmetatable({env = env, roster = roster, classes = classes or {},
        spawnWatchers = spawnWatchers or {}}, Actor)
end

local function lookup(env, path)
    local ok, object = pcall(env.StaticFindObject, path)
    if ok and Actor.valid(object) then return object end
end

function Actor:resolveNavigation()
    if not Actor.valid(self.navigation) then self.navigation = lookup(self.env, NAVIGATION) end
end

local function companionController(object)
    if not Actor.valid(object) then return nil, "invalid_actor" end
    local saved = controllers[object]
    if saved and Actor.valid(saved.controller) then return saved.controller end

    local now = os.clock()
    if not saved or now >= saved.retryAt then
        local ok, controller = pcall(invoke, object, "GetController")
        local valid = ok and Actor.valid(controller)
        controllers[object] = {controller = valid and controller or nil, retryAt = now + CONTROLLER_RETRY}
        if valid then return controller end
    end
    return nil, "controller_unavailable"
end

function Actor.forgetController(object)
    if object then controllers[object] = nil end
end

function Actor.moveToActor(object, goal, radius)
    if not Actor.valid(goal) then return nil, "invalid_goal" end
    if not finite(radius) or radius < 0 then return nil, "invalid_radius" end
    local controller, reason = companionController(object)
    if not controller then return nil, reason end
    local ok, result = pcall(invoke, controller, "MoveToActor", goal, radius, true, true, true, nil, true)
    if not ok or not finite(result) then return nil, "move_to_actor_failed", true end
    return result
end

function Actor:moveToPoint(object, point)
    point = vector(point)
    if not point then return nil, "invalid_point" end
    local controller, reason = companionController(object)
    if not controller then return nil, reason end
    if not self.moveHelperResolved then
        self.moveHelper = lookup(self.env, AI_HELPER)
        self.moveHelperResolved = true
    end
    if not Actor.valid(self.moveHelper) then return nil, "move_helper_unavailable" end
    if not Actor.valid(controller) then return nil, "controller_unavailable" end
    local ok, result = pcall(invoke, self.moveHelper, "SimpleMoveToLocation", controller, point)
    if not ok or result == false then return nil, "move_to_point_failed", true end
    return true
end

function Actor.moveStatus(object)
    local controller, reason = companionController(object)
    if not controller then return nil, reason end
    local ok, result = pcall(invoke, controller, "GetMoveStatus")
    if not ok or not finite(result) then return nil, "move_status_unavailable" end
    return result
end

function Actor.stopMove(object)
    local controller, reason = companionController(object)
    if not controller then return nil, reason end
    local ok, result = pcall(invoke, controller, "StopMovement")
    if not ok or result == false then return nil, "stop_move_failed" end
    return true
end

function Actor.movement(object)
    local movement = Actor.get(object, "CharacterMovement")
    if not Actor.valid(movement) then return nil, "movement_unavailable" end
    return movement
end

local function readRunSpeed(movement)
    local speed = Actor.get(movement, "MaxRunSpeedOverride")
    if not finite(speed) then return nil, "run_speed_unavailable" end
    return speed
end

local function writeRunSpeed(movement, value)
    movement.MaxRunSpeedOverride = value
end

function Actor.runSpeed(object)
    local movement, reason = Actor.movement(object)
    if not movement then return nil, reason end
    local speed, readReason = readRunSpeed(movement)
    return speed, readReason, movement
end

function Actor.setComponentRunSpeed(movement, value)
    if not Actor.valid(movement) then return nil, "movement_unavailable" end
    if not finite(value) then return nil, "invalid_run_speed" end
    local expected = string.unpack("f", string.pack("f", value))
    if not finite(expected) then return nil, "invalid_run_speed" end
    if not pcall(writeRunSpeed, movement, expected) then return nil, "run_speed_write_failed" end
    local readback, reason = readRunSpeed(movement)
    if readback == nil then return nil, reason end
    if readback ~= expected then return nil, "run_speed_readback_mismatch" end
    return readback
end

function Actor.setRunSpeed(object, value)
    local movement, reason = Actor.movement(object)
    if not movement then return nil, reason end
    return Actor.setComponentRunSpeed(movement, value)
end

function Actor:resolveClass(def, allowLoad)
    local classPath = def.classPath
    local available = self.classes[classPath]
    -- Cache the availability result so a collected UClass wrapper cannot trigger another load.
    if available ~= nil then return available or nil end
    local class = lookup(self.env, classPath)
    if not class and allowLoad and type(self.env.LoadAsset) == "function" then
        -- Cooked registries can expose either object name.
        for _, path in ipairs({classPath, (classPath:gsub("_C$", ""))}) do
            pcall(self.env.LoadAsset, path)
            class = lookup(self.env, classPath)
            if class then break end
        end
    end
    if class then
        self.classes[classPath] = true
        return true
    end
    if allowLoad then self.classes[classPath] = false end
end

local function rotation(yaw)
    return {Pitch = 0, Yaw = yaw, Roll = 0}
end

local function projectToNavigation(self, pawn, point, extent)
    if not Actor.valid(pawn) then return nil, "invalid_navigation_context" end
    local out = {}
    if Actor.call(self.navigation, "K2_ProjectPointToNavigation", pawn, point, out, nil, nil, extent) ~= true then
        return nil, "navigation_projection_failed"
    end
    local projected = vector(out.ProjectedLocation or out)
    if not projected then return nil, "invalid_projected_point" end
    return projected
end

function Actor:projectPoint(pawn, point)
    point = vector(point)
    if not point then return nil, "invalid_point" end
    return projectToNavigation(self, pawn, point, STATION_EXTENT)
end

-- Placement keeps companions on EVE's floor: a candidate must project onto the navmesh
-- within FLOOR_TOLERANCE of EVE's own ground and have a full, short path to her.
local FLOOR_EXTENT = {X = 80, Y = 80, Z = 120}
local FLOOR_TOLERANCE = 150
local MAX_CANDIDATES = 10

local function groundOf(self, pawn, eve)
    local ground = projectToNavigation(self, pawn, {X = eve.X, Y = eve.Y, Z = eve.Z - 90}, {X = 50, Y = 50, Z = 200})
    return ground or {X = eve.X, Y = eve.Y, Z = eve.Z - 90}
end

local function reachable(self, pawn, from, to)
    local path = Actor.call(self.navigation, "FindPathToLocationSynchronously", pawn, from, to, nil, nil)
    if not Actor.valid(path) or Actor.call(path, "IsValid") ~= true or Actor.call(path, "IsPartial") == true then
        return false
    end
    local length = Actor.call(path, "GetPathLength")
    local straight = math.sqrt(Actor.distance2(from, to))
    return finite(length) and length <= math.max(straight * 3, straight + 600)
end

local function candidate(self, pawn, ground, x, y)
    local point = projectToNavigation(self, pawn, {X = x, Y = y, Z = ground.Z}, FLOOR_EXTENT)
    if not point or math.abs(point.Z - ground.Z) > FLOOR_TOLERANCE then return nil end
    if not reachable(self, pawn, point, ground) then return nil end
    return {X = point.X, Y = point.Y, Z = point.Z + 90}
end

local function facing(point, eve)
    return rotation(math.deg(math.atan(eve.Y - point.Y, eve.X - point.X)))
end

local function behindCamera(point, camera, yaw, pitch)
    local y, p = math.rad(yaw), math.rad(pitch)
    local dot = (point.X - camera.X) * math.cos(p) * math.cos(y)
        + (point.Y - camera.Y) * math.cos(p) * math.sin(y)
        + (point.Z - camera.Z) * math.sin(p)
    return dot < 0
end

function Actor:placement(def, ctx, preferOffscreen)
    local eve = Actor.position(ctx.pawn)
    local rot = Actor.call(ctx.pawn, "K2_GetActorRotation")
    if not eve or not rot or not finite(rot.Yaw) then return nil end
    if not Actor.valid(self.navigation) then return nil end
    local ground = groundOf(self, ctx.pawn, eve)
    local tries = 0
    local function try(x, y, accept)
        if tries >= MAX_CANDIDATES then return nil end
        tries = tries + 1
        local point = candidate(self, ctx.pawn, ground, x, y)
        if point and (not accept or accept(point)) then return point end
    end
    local function around(yaw, radius, accept)
        local angle = math.rad(yaw)
        return try(ground.X + math.cos(angle) * radius, ground.Y + math.sin(angle) * radius, accept)
    end

    if preferOffscreen then
        local manager = Actor.get(ctx.controller, "PlayerCameraManager")
        local camera = vector(Actor.call(manager, "GetCameraLocation"))
        local view = Actor.call(manager, "GetCameraRotation")
        if camera and view and finite(view.Yaw) and finite(view.Pitch) then
            local hidden = function(point) return behindCamera(point, camera, view.Yaw, view.Pitch) end
            -- Behind the camera horizontally, but measured from EVE's floor.
            local yaw = math.rad(view.Yaw + def.slotAngle)
            local point = try(camera.X + math.cos(yaw) * def.slotRadius, camera.Y + math.sin(yaw) * def.slotRadius, hidden)
                or around(view.Yaw + 180, def.slotRadius + 300, hidden)
            if point then return point, facing(point, eve), tries end
        end
    end

    local point = around(rot.Yaw + def.slotAngle, def.slotRadius)
    if point then return point, facing(point, eve), tries end
    for _, id in ipairs(self.roster.order) do
        if id ~= def.id then
            point = around(rot.Yaw + self.roster[id].slotAngle, def.slotRadius)
            if point then return point, facing(point, eve), tries end
        end
    end
    for _, yaw in ipairs({180, 90, -90, 0}) do
        point = around(rot.Yaw + yaw, 150)
        if point then return point, facing(point, eve), tries end
    end
    return nil, nil, tries
end

function Actor:teleport(entry, ctx, offscreen)
    local point, rot = self:placement(entry.def, ctx, offscreen)
    if not point then return false, "no_ground" end
    if Actor.call(entry.actor, "K2_TeleportTo", point, rot) ~= true then return false, "teleport_failed" end
    local loc = Actor.position(entry.actor)
    if not loc or Actor.distance2(loc, point) >= 150^2 then return false, "teleport_failed", true end
    return true, "ok", true
end

function Actor:watchSpawn(def)
    local path = def.classPath
    local watcher = self.spawnWatchers[path]
    if not watcher then
        -- UE4SS supplies no hook IDs for this API. Keep one dispatcher per class,
        -- using the same registry across soft reloads; a closed buffer ignores events.
        watcher = {}
        self.spawnWatchers[path] = watcher
        if type(self.env.NotifyOnNewObject) == "function" then
            pcall(self.env.NotifyOnNewObject, path, function(object)
                local buffer = watcher.buffer
                if buffer and object then buffer[#buffer + 1] = object end
            end)
        end
    end
    local buffer = {}
    watcher.buffer = buffer
    return buffer
end

function Actor:finishSpawn(def, buffer)
    local watcher = self.spawnWatchers[def.classPath]
    if watcher and watcher.buffer == buffer then watcher.buffer = nil end
end

function Actor:scan(def)
    local ok, objects = pcall(self.env.FindAllOf, def.className)
    if not ok or objects ~= nil and type(objects) ~= "table" then return nil end
    return objects or {}
end

function Actor:request(def, ctx, point, rot)
    local playerId = Actor.get(Actor.get(ctx.controller, "PlayerState"), "PlayerId")
    if type(playerId) ~= "number" then return false end
    local ok, none = pcall(self.env.FName, "None")
    if not ok then return false end
    local called, result = Actor.invoke(ctx.controller, "ServerRequest_CreateActor",
        def.characterId, point, rot, false, true, playerId, 0, 0, none, false)
    return called and result ~= false
end

function Actor.taggedUid(object)
    local tags = Actor.get(object, "Tags")
    if not tags then return nil end
    for i = 1, #tags do
        local tag = tags[i]:ToString()
        if tag:sub(1, #Actor.tagPrefix) == Actor.tagPrefix then
            local uid = tag:sub(#Actor.tagPrefix + 1)
            if uid:match("^[%w_%-]+$") then return uid end
        end
    end
end

function Actor.tribe(object)
    local value = Actor.get(object, "Tribe")
    local ok, name = pcall(invoke, value, "ToString")
    if ok then return name end
end

local function mark(object, tag, tribe, env)
    if Actor.tribe(object) ~= tribe then return false, "spawn_tribe_mismatch" end
    local tags = object.Tags
    local slot = #tags + 1
    for index = 1, #tags do
        if tags[index]:ToString():sub(1, #Actor.tagPrefix) == Actor.tagPrefix then
            slot = index
            break
        end
    end
    tags[slot] = env.FName(tag)
    if tags[slot]:ToString() ~= tag then return false, "tag_readback_failed" end
    return true
end

function Actor:mark(object, uid, tribe)
    if not Actor.valid(object) then return false, "invalid_actor" end
    local ok, success, reason = pcall(function()
        return mark(object, Actor.tagPrefix .. uid, tribe, self.env)
    end)
    if not ok then return false, tostring(success) end
    return success, reason
end

function Actor.stop(object, reason)
    local ok, result = Actor.invoke(Actor.get(object, "BrainComponent"), "StopLogic", reason)
    return ok and result ~= false
end

function Actor.destroy(object)
    if not Actor.valid(object) then return true end
    local ok, result = Actor.invoke(object, "K2_DestroyActor")
    return ok and result ~= false
end

function Actor.visibility(object, hidden)
    local called, result = Actor.invoke(object, "SetActorHiddenInGame", hidden)
    local collisionCalled, collisionResult = Actor.invoke(object, "SetActorEnableCollision", not hidden)
    return called and result ~= false and collisionCalled and collisionResult ~= false
end

return Actor
