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
local STATION_EXTENT = {X = 150, Y = 150, Z = 120}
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

-- passThrough(companion, eve, on, state?): all character collision primitives ignore
-- the other actor when moving, plus ASBCharacter overlap/push flags and player channel
-- response when distinct. World and enemy collision stay intact.
local PASS_FLAGS = {"bIgnoreCharacterCollision", "bDisableLocationFromOverlapCollision", "bDisableMoveCollisionOverlap"}
local EXTRA_CAPSULES = {"OverlapBodyCollision", "PhysicsCapsuleCollision"}

local function characterPrimitives(actor, root)
    local list = {root}
    local rootAddr = address(root)
    for _, field in ipairs(EXTRA_CAPSULES) do
        local comp = Actor.get(actor, field)
        if Actor.valid(comp) then
            local compAddr = address(comp)
            if (rootAddr and compAddr) and compAddr ~= rootAddr or (not rootAddr and comp ~= root) then
                list[#list + 1] = comp
            end
        end
    end
    return list
end

function Actor.passThrough(object, other, on, state, combatSolid)
    local own = Actor.call(object, "K2_GetRootComponent")
    local flag = on == true
    if not flag and state and Actor.valid(own) then
        local ownParts = characterPrimitives(object, own)
        if state.flags then
            for field, original in pairs(state.flags) do
                pcall(function() object[field] = original end)
            end
            state.flags, state.flagsApplied = nil, nil
        end
        if state.channel and state.channels then
            for i, comp in ipairs(ownParts) do
                local resp = state.channels[i]
                if type(resp) == "number" then
                    Actor.invoke(comp, "SetCollisionResponseToChannel", state.channel, resp)
                end
            end
            state.channel, state.channels = nil, nil
        end
        state.applied = nil
    end
    local theirs = Actor.call(other, "K2_GetRootComponent")
    if not Actor.valid(own) or not Actor.valid(theirs) then
        if not flag and Actor.valid(own) then return true end
        return nil, "pass_through_unavailable"
    end
    local first = Actor.invoke(own, "IgnoreActorWhenMoving", other, flag)
    local second = Actor.invoke(theirs, "IgnoreActorWhenMoving", object, flag)
    if not first or not second then return nil, "pass_through_failed" end
    local ownParts = characterPrimitives(object, own)
    local theirParts = characterPrimitives(other, theirs)
    for i = 2, #ownParts do Actor.invoke(ownParts[i], "IgnoreActorWhenMoving", other, flag) end
    for i = 2, #theirParts do Actor.invoke(theirParts[i], "IgnoreActorWhenMoving", object, flag) end
    if flag then
        if state and not state.flags then
            local saved = {}
            for _, field in ipairs(PASS_FLAGS) do
                local current = Actor.get(object, field)
                if type(current) == "boolean" then saved[field] = current end
            end
            state.flags = saved
        end
        -- During combat, keep actor-specific EVE/peer ignores and EVE channel ignores on,
        -- but restore global character collision flags so companions never phase inside enemy
        -- capsules and wedge enemy movement (bStartPenetrating).
        if combatSolid == true then
            if state and state.flagsApplied and state.flags then
                for field, original in pairs(state.flags) do
                    pcall(function() object[field] = original end)
                end
                state.flagsApplied = false
            end
        else
            local needFlags = not state or not state.flagsApplied or Actor.get(object, PASS_FLAGS[1]) ~= true
            if needFlags then
                for _, field in ipairs(PASS_FLAGS) do
                    pcall(function() object[field] = true end)
                end
                if state then state.flagsApplied = true end
            end
        end
        if not state or not state.applied then
            local eveChannel = Actor.call(theirs, "GetCollisionObjectType")
            local ownChannel = Actor.call(own, "GetCollisionObjectType")
            if type(eveChannel) == "number" and type(ownChannel) == "number" and eveChannel ~= ownChannel and eveChannel > 2 then
                if state and not state.channels then
                    local saved = {}
                    for i, comp in ipairs(ownParts) do
                        local resp = Actor.call(comp, "GetCollisionResponseToChannel", eveChannel)
                        if type(resp) == "number" then saved[i] = resp end
                    end
                    state.channel = eveChannel
                    state.channels = saved
                end
                for _, comp in ipairs(ownParts) do
                    Actor.invoke(comp, "SetCollisionResponseToChannel", eveChannel, 0)
                end
            end
            if state then state.applied = true end
        end
    end
    return true
end

function Actor.ignorePeer(object, other, on)
    local own = Actor.call(object, "K2_GetRootComponent")
    local theirs = Actor.call(other, "K2_GetRootComponent")
    if not Actor.valid(own) or not Actor.valid(theirs) then return false end
    local flag = on == true
    for _, comp in ipairs(characterPrimitives(object, own)) do
        Actor.invoke(comp, "IgnoreActorWhenMoving", other, flag)
    end
    for _, comp in ipairs(characterPrimitives(other, theirs)) do
        Actor.invoke(comp, "IgnoreActorWhenMoving", object, flag)
    end
    return true
end

function Actor.isGrounded(object)
    local move = Actor.movement(object)
    if not move then return true end
    local grounded = Actor.call(move, "IsMovingOnGround")
    return grounded ~= false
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
    -- Successful availability survives wrapper collection. A later explicit request may retry a miss.
    if available == true then return true end
    local class = lookup(self.env, classPath)
    if not class and allowLoad and self.env.LoadAsset ~= nil then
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

-- Placement keeps companions on EVE's floor: a candidate must project onto the navmesh
-- within FLOOR_TOLERANCE of EVE's own ground and have a full, short path to her.
local FLOOR_EXTENT = {X = 80, Y = 80, Z = 120}
local FLOOR_TOLERANCE = 150
local MAX_CANDIDATES = 10

local function groundOf(self, pawn, eve)
    local ground = projectToNavigation(self, pawn, {X = eve.X, Y = eve.Y, Z = eve.Z - 90}, {X = 50, Y = 50, Z = 200})
    return ground or {X = eve.X, Y = eve.Y, Z = eve.Z - 90}
end

-- A side-step is cosmetic. If it would send the companion onto a different
-- floor or around a blocked nav edge, leave the regular follow path available.
function Actor:projectPoint(ctx, point, from, actor)
    if self.stationCheckUsed then return nil, "deferred" end
    self.stationCheckUsed = true
    local eve = Actor.position(ctx.pawn)
    if not point or not from or not eve or not Actor.valid(ctx.controller) then return nil end
    local ground = groundOf(self, ctx.pawn, eve)
    local dest = projectToNavigation(self, ctx.pawn, {X = point.X, Y = point.Y, Z = ground.Z}, STATION_EXTENT)
    if not dest or math.abs(dest.Z - ground.Z) > FLOOR_TOLERANCE then return nil end
    local foot = vector(Actor.call(actor, "GetActorBottomLocation"))
    local height = foot and foot.Z - ground.Z or from.Z - eve.Z
    if math.abs(height) > FLOOR_TOLERANCE then return nil end
    local start = foot or {X = from.X, Y = from.Y, Z = ground.Z}
    local ok, blocked = Actor.invoke(self.navigation, "NavigationRaycast", ctx.pawn, start, dest, {}, nil, ctx.controller)
    if ok and blocked == false then return dest end
end

local function reachable(self, pawn, from, to)
    local path = Actor.call(self.navigation, "FindPathToLocationSynchronously", pawn, from, to, nil, nil)
    if not Actor.valid(path) or Actor.call(path, "IsValid") ~= true or Actor.call(path, "IsPartial") == true then
        return false
    end
    local length = Actor.call(path, "GetPathLength")
    local straight = math.sqrt(Actor.distance2(from, to))
    return finite(length) and length <= math.max(straight * 4, straight + 1200)
end

local function candidate(self, pawn, ground, x, y)
    local point = projectToNavigation(self, pawn, {X = x, Y = y, Z = ground.Z}, FLOOR_EXTENT)
    if not point or math.abs(point.Z - ground.Z) > FLOOR_TOLERANCE then return nil end
    if self.pathsLeft ~= nil then
        if self.pathsLeft == 0 then return nil, "pending" end
        self.pathsLeft = self.pathsLeft - 1
    end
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

local function horizontalNear(a, b)
    return (a.X - b.X)^2 + (a.Y - b.Y)^2 <= FLOOR_TOLERANCE^2
end

-- The game's combat lock may be absent on NPCs. Never substitute EVE's lock,
-- the follow goal or the cosmetic look-at actor. Only positive readbacks can veto.
-- COMPANION_CHASE_LIMIT stays strictly inside sc_tree.lua CHASE_RANGE (4800) so a
-- companion with hasEnemy == true is always within her own SC_MoveEnemy range guard.
local LEASH_IDLE, LEASH_BATTLE, COMPANION_CHASE_LIMIT = 1800, 3000, 4600

function Actor:lockBarrier(entry, ctx, now, inBattle)
    local actor = entry.actor
    local target = Actor.call(actor, "GetLockOnTargetCharacter")
    local key = address(target)
    if key == entry.lockTarget and now < (entry.nextLockCheck or 0) then
        return entry.lockBarrier, entry.hasValidLock == true
    end
    entry.nextLockCheck = now + 0.5
    if not key then
        if now >= (entry.barrierUntil or 0) then entry.lockBarrier = nil end
        entry.lockTarget, entry.obstructedAt, entry.hasValidLock = nil, nil, nil
        return entry.lockBarrier, false
    end
    if key ~= entry.lockTarget then
        entry.lockTarget, entry.lockBarrier, entry.obstructedAt, entry.barrierUntil = key, nil, nil, nil
    end
    local reason, blockedSample
    if not Actor.inWorld(target, ctx) then
        reason = "world"
    elseif key == address(ctx.pawn) or key == address(actor) or Actor.taggedUid(target) then
        reason = "friendly"
    elseif Actor.hidden(target) then
        reason = "hidden"
    else
        local from = vector(Actor.call(actor, "GetActorBottomLocation"))
        local to = vector(Actor.call(target, "GetActorBottomLocation"))
        local eveFoot = vector(Actor.call(ctx.pawn, "GetActorBottomLocation")) or Actor.position(ctx.pawn)
        local actorPos = from or Actor.position(actor)
        local foePos = to or Actor.position(target)
        local maxRange = inBattle and LEASH_BATTLE or LEASH_IDLE
        local actorGrounded = Actor.isGrounded(actor)
        local targetGrounded = Actor.isGrounded(target)
        local verticalLimit = (actorGrounded and targetGrounded) and 400 or 1400
        local refZ = (not actorGrounded and Actor.isGrounded(ctx.pawn) and eveFoot and eveFoot.Z) or (from and from.Z)
        if eveFoot and foePos and (foePos.X - eveFoot.X)^2 + (foePos.Y - eveFoot.Y)^2 > maxRange^2 then
            reason = "leash"
        elseif actorPos and foePos and (foePos.X - actorPos.X)^2 + (foePos.Y - actorPos.Y)^2 > COMPANION_CHASE_LIMIT^2 then
            reason = "leash"
        elseif refZ and to and math.abs(refZ - to.Z) > verticalLimit then
            reason = "floor"
        elseif from and to and actorGrounded and targetGrounded and self.sightLeft and self.sightLeft > 0 then
            self.sightLeft = self.sightLeft - 1
            local controller = companionController(actor)
            local visible = Actor.call(controller, "LineOfSightTo", target, {X = 0, Y = 0, Z = 0}, false)
            if visible == false then
                local stacked = horizontalNear(from, to) and math.abs(from.Z - to.Z) > FLOOR_TOLERANCE
                local navBlocked = stacked
                if not navBlocked and Actor.call(self.navigation, "NavigationRaycast",
                    ctx.pawn, from, to, {}, nil, controller) == true then
                    if Actor.get(self.navigation, "FindPathToLocationSynchronously") == nil then
                        navBlocked = true
                    elseif self.pathsLeft == nil or self.pathsLeft > 0 then
                        if self.pathsLeft ~= nil then self.pathsLeft = self.pathsLeft - 1 end
                        navBlocked = not reachable(self, ctx.pawn, from, to)
                    else
                        entry.nextLockCheck = now
                        return entry.lockBarrier, entry.hasValidLock == true
                    end
                end
                if navBlocked then
                    blockedSample = true
                    entry.obstructedAt = entry.obstructedAt or now
                    local hold = inBattle and 1.5 or 0.5
                    if now - entry.obstructedAt >= hold then reason = "obstructed" end
                end
            end
        elseif from and to and actorGrounded and targetGrounded then
            -- Another member used this pump's trace. Retry next survey in rotated order.
            entry.nextLockCheck = now
            return entry.lockBarrier, entry.hasValidLock == true
        end
    end
    if not blockedSample then entry.obstructedAt = nil end
    entry.lockBarrier = reason
    entry.hasValidLock = reason == nil
    entry.barrierUntil = reason and now + 1 or nil
    return reason, reason == nil
end

function Actor:beginNavigationPump(worldKey)
    self.pathsLeft, self.sightLeft, self.stationCheckUsed = 2, 1, false
    if self.searchWorld ~= worldKey then
        self.searchWorld, self.placementCursor = worldKey, {}
    end
end

function Actor:placement(def, ctx, preferOffscreen)
    local eve = Actor.position(ctx.pawn)
    local rot = Actor.call(ctx.pawn, "K2_GetActorRotation")
    if not eve or not rot or not finite(rot.Yaw) then return nil end
    if not Actor.valid(self.navigation) then return nil end
    local ground = groundOf(self, ctx.pawn, eve)
    self.placementCursor = self.placementCursor or {}
    local key = (def.characterRow or def.id) .. (preferOffscreen and ":off" or ":near")
    local cursor = self.placementCursor[key]
    local skip = cursor and Actor.distance2(cursor.eve, eve) < 100^2 and cursor.index or 0
    local tries, pending = 0, false
    local function try(x, y, accept)
        if tries >= MAX_CANDIDATES then return nil end
        tries = tries + 1
        if tries <= skip then return nil end
        if pending then return nil end
        local point, reason = candidate(self, ctx.pawn, ground, x, y)
        if reason == "pending" then
            self.placementCursor[key] = {eve = eve, index = tries - 1}
            pending = true
            return nil
        end
        self.placementCursor[key] = nil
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
    if not pending then self.placementCursor[key] = nil end
    return nil, nil, tries, pending and "pending" or "no_ground"
end

function Actor:frontPlacement(def, ctx)
    local eve = Actor.position(ctx.pawn)
    local rot = Actor.call(ctx.pawn, "K2_GetActorRotation")
    if not eve or not rot or not finite(rot.Yaw) then return nil end
    if not Actor.valid(self.navigation) then return nil end
    local ground = groundOf(self, ctx.pawn, eve)
    local forwardYaw = Actor.controlYaw(ctx.controller) or rot.Yaw
    self.placementCursor = self.placementCursor or {}
    local key = (def.characterRow or def.id) .. ":front"
    local cursor = self.placementCursor[key]
    local skip = cursor and Actor.distance2(cursor.eve, eve) < 100^2 and cursor.index or 0
    local tries = 0
    for _, radius in ipairs({420, 300, 560}) do
        for _, offset in ipairs({0, 25, -25}) do
            tries = tries + 1
            if tries > skip then
                local angle = math.rad(forwardYaw + offset)
                local point, reason = candidate(self, ctx.pawn, ground,
                    ground.X + math.cos(angle) * radius, ground.Y + math.sin(angle) * radius)
                if reason == "pending" then
                    self.placementCursor[key] = {eve = eve, index = tries - 1}
                    return nil, nil, tries, "pending"
                end
                self.placementCursor[key] = nil
                if point then return point, facing(point, eve), tries end
            end
        end
    end
    self.placementCursor[key] = nil
    return self:placement(def, ctx, false)
end

function Actor:teleport(entry, ctx, offscreen)
    local point, rot, _, reason = self:placement(entry.def, ctx, offscreen)
    if not point then return false, reason or "no_ground" end
    if Actor.call(entry.actor, "K2_TeleportTo", point, rot) ~= true then return false, "teleport_failed" end
    local loc = Actor.position(entry.actor)
    if not loc or Actor.distance2(loc, point) >= 150^2 then return false, "teleport_failed", true end
    return true, "ok", true
end

local function spawnWatcher(self, path, skipLookup)
    local watcher = self.spawnWatchers[path]
    if not watcher or watcher.unhooked then
        if self.env.NotifyOnNewObject == nil then return nil end
        -- NotifyOnNewObject is a void native hook that ignores unloaded Blueprint paths;
        -- verify non-base Blueprint classes are loaded in memory before registering.
        if path ~= "/Script/SB.SBCharacter" and self.env.StaticFindObject ~= nil then
            if skipLookup or (self.classes[path] ~= true and not lookup(self.env, path)) then
                return nil
            end
            self.classes[path] = true
        end
        -- UE4SS supplies no hook IDs for this API. Keep one dispatcher per class,
        -- using the same registry across soft reloads; a closed buffer ignores events.
        watcher = watcher or {buffers = {}, activeCount = 0}
        local registered, result = pcall(self.env.NotifyOnNewObject, path, function(object)
            if not object or (watcher.activeCount or 0) <= 0 then return end
            for buffer in pairs(watcher.buffers) do
                if #buffer < 64 then buffer[#buffer + 1] = object else buffer.overflow = true end
            end
        end)
        if not registered or result == false then return nil end
        watcher.unhooked = nil
        self.spawnWatchers[path] = watcher
    end
    return watcher
end

function Actor:watchSpawn(def, point, skipLookup)
    local watcher = spawnWatcher(self, def.classPath, skipLookup)
    -- Never fall back to /Script/SB.SBCharacter for Squad Blueprints: UE4's FAsyncLoadingThread
    -- constructs unloaded character CDOs off the game thread, and NotifyOnNewObject on the base
    -- class would enter the Lua VM concurrently with game-thread polling or asset streaming.
    -- Unloaded Squad Blueprints have def.className and are claimed safely on the game thread via scan.
    if not watcher and def.classPath ~= "/Script/SB.SBCharacter"
        and def.className and self.env.FindAllOf ~= nil then
        watcher = self.spawnWatchers[def.classPath]
        if not watcher then
            watcher = {buffers = {}, activeCount = 0, unhooked = true}
            self.spawnWatchers[def.classPath] = watcher
        end
    end
    if not watcher then return nil end
    local buffer = {watcher = watcher, unhooked = watcher.unhooked == true, classPath = def.classPath}
    -- Pool reuse may reactivate a previously confirmed companion without firing
    -- NotifyOnNewObject; Companions:claim filters active, hidden, and tagged handles.
    for _, previous in ipairs(watcher.known or {}) do
        if Actor.valid(previous) then
            buffer[#buffer + 1] = previous
        end
    end
    if watcher.buffers then
        if not watcher.buffers[buffer] then
            watcher.buffers[buffer] = true
            watcher.activeCount = (watcher.activeCount or 0) + 1
        end
    else
        watcher.buffer = buffer -- dispatcher inherited from a 2.2.0 soft reload
    end
    return buffer
end

function Actor:rememberSpawn(buffer, object)
    local watcher = buffer and buffer.watcher
    if not watcher then return end
    if watcher.unhooked and buffer.classPath then
        spawnWatcher(self, buffer.classPath)
        buffer.unhooked = watcher.unhooked == true
    end
    local known = watcher.known or {}
    watcher.known = known
    local addr = Actor.address(object)
    for i = #known, 1, -1 do
        local other = Actor.address(known[i])
        if not other or other == addr then table.remove(known, i) end
    end
    if #known >= 8 then table.remove(known, 1) end
    known[#known + 1] = object
end

function Actor:finishSpawn(def, buffer)
    local watcher = buffer and buffer.watcher or self.spawnWatchers[def.classPath]
    if watcher and buffer then
        if watcher.buffers then
            if watcher.buffers[buffer] then
                watcher.buffers[buffer] = nil
                watcher.activeCount = math.max(0, (watcher.activeCount or 1) - 1)
            end
        elseif watcher.buffer == buffer then
            watcher.buffer = nil
        end
    end
end

function Actor:scan(def)
    if not def.className then return nil end
    local ok, objects = pcall(self.env.FindAllOf, def.className)
    if not ok or objects ~= nil and type(objects) ~= "table" then return nil end
    return objects or {}
end

function Actor:request(def, ctx, point, rot)
    local playerId = Actor.get(Actor.get(ctx.controller, "PlayerState"), "PlayerId")
    if type(playerId) ~= "number" then return false end
    local ok, none = pcall(self.env.FName, "None")
    if not ok or not none then return false end
    local called, result = Actor.invoke(ctx.controller, "ServerRequest_CreateActor",
        def.characterId, point, rot, false, true, playerId, 0, 0, none, false)
    return called and result ~= false
end

function Actor.inspectTags(object)
    local tags = Actor.get(object, "Tags")
    if not tags then return nil, false end
    if type(tags) ~= "table" and type(tags.IsValid) == "function" and not Actor.valid(tags) then
        return nil, false
    end
    local ok, foundUid, hasStory = pcall(function()
        local uid, story = nil, false
        local count = type(tags.GetArrayNum) == "function" and tags:GetArrayNum() or #tags
        for i = 1, count do
            local tag = tags[i]:ToString()
            if tag ~= "" and tag ~= "None" then
                if tag:sub(1, #Actor.tagPrefix) == Actor.tagPrefix then
                    if not uid then
                        local parsed = tag:sub(#Actor.tagPrefix + 1)
                        if parsed:match("^[%w_%-]+$") then uid = parsed end
                    end
                elseif not story then
                    local lower = tag:lower()
                    if tag == "N_Tachy" or lower == "plot" or lower == "originalstory"
                        or lower:sub(1, 5) == "story" or lower:sub(1, 5) == "quest"
                        or lower:sub(1, 8) == "cutscene" or lower:sub(1, 8) == "levelseq" then
                        story = true
                    end
                end
            end
        end
        return uid, story
    end)
    if ok then return foundUid, hasStory == true end
    return nil, false
end

function Actor.hasStoryTag(object)
    local _, story = Actor.inspectTags(object)
    return story
end
Actor.hasForeignTag = Actor.hasStoryTag

local function unwrapParam(value)
    local luaType = type(value)
    if luaType == "userdata" or luaType == "table" then
        local okType, kind = pcall(invoke, value, "type")
        if okType and (kind == "RemoteUnrealParam" or kind == "LocalUnrealParam") then
            local okGet, inner = pcall(invoke, value, "get")
            if okGet then return inner end
        end
    end
    return value
end

local function validOr(primary, fallback)
    primary = unwrapParam(primary)
    if Actor.valid(primary) then return primary end
    fallback = unwrapParam(fallback)
    if Actor.valid(fallback) then return fallback end
    return nil
end

function Actor.matchesCharacter(object, def, stances, checkStance)
    if not Actor.valid(object) or Actor.hasStoryTag(object) then return false end
    local ok, matched = pcall(function()
        local info = unwrapParam(object.BroadcastSpawnInfo)
        local infoOk = type(info) == "table"
            or (Actor.valid(info) and Actor.call(info, "IsMappedToObject") ~= false)
        local id = infoOk and info.CharacterDataId or nil
        if def.characterId and type(id) == "number" and id ~= 0 and id ~= def.characterId then return false end
        if checkStance and stances and (type(id) ~= "number" or id == 0) then
            local current = Actor.call(object, "GetCurrentStanceName")
            if type(current) ~= "string" and current ~= nil then current = current:ToString() end
            if type(current) == "string" and current ~= "" and current ~= "None" and not stances[current] then
                return false
            end
        end
        return true
    end)
    return ok and matched == true
end

function Actor.taggedUid(object)
    local uid = Actor.inspectTags(object)
    return uid
end

function Actor.tribe(object)
    local value = Actor.get(object, "Tribe")
    local ok, name = pcall(invoke, value, "ToString")
    if ok then return name end
end

local function mark(object, tag, tribe, env)
    if Actor.tribe(object) ~= tribe then return false, "spawn_tribe_mismatch" end
    local tags = object.Tags
    if not tags or (type(tags) ~= "table" and not Actor.valid(tags)) then
        return false, "tags_unavailable"
    end
    local count = type(tags.GetArrayNum) == "function" and tags:GetArrayNum() or #tags
    local slot = count + 1
    for index = 1, count do
        local existing = tags[index]:ToString()
        if existing == "None" or existing:sub(1, #Actor.tagPrefix) == Actor.tagPrefix then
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

function Actor:unmark(object, uid)
    if not Actor.valid(object) or not self.env or self.env.FName == nil then return end
    pcall(function()
        local tags = object.Tags
        if not tags or (type(tags) ~= "table" and not Actor.valid(tags)) then return end
        local expected = uid and (Actor.tagPrefix .. uid) or nil
        local count = type(tags.GetArrayNum) == "function" and tags:GetArrayNum() or #tags
        for index = 1, count do
            local existing = tags[index]:ToString()
            if existing == expected or (not expected and existing:sub(1, #Actor.tagPrefix) == Actor.tagPrefix) then
                tags[index] = self.env.FName("None")
            end
        end
    end)
end

function Actor.stop(object, reason)
    local ok, result = Actor.invoke(Actor.get(object, "BrainComponent"), "StopLogic", reason)
    return ok and result ~= false
end

local PAWN_CLASS_PATH = "/Script/Engine.Pawn"
local WORLD_SETTINGS_CLASS_PATH = "/Script/Engine.WorldSettings"
local cachedPawnClass, cachedWorldSettingsClass
local pawnClassLookedUp, worldSettingsClassLookedUp = false, false

local function shortObjectName(object)
    if not Actor.valid(object) then return nil end
    local fname = Actor.call(object, "GetFName")
    if type(fname) == "string" and fname ~= "" then return fname end
    if fname ~= nil then
        local ok, text = pcall(invoke, fname, "ToString")
        if ok and type(text) == "string" and text ~= "" then return text end
    end
end

-- Fast O(1) class-chain check via GetClass() -> GetSuperStruct() (zero StaticFindObject scan!),
-- falling back to negatively-cached StaticFindObject + IsA only when GetClass is absent in unit mocks.
local function isObjectOfEngineClass(object, className, classPath, env, isPawnCheck)
    if not Actor.valid(object) then return false end
    local cls = Actor.call(object, "GetClass")
    if Actor.valid(cls) then
        local cur = cls
        for _ = 1, 10 do
            if not Actor.valid(cur) then break end
            if shortObjectName(cur) == className then return true end
            cur = Actor.call(cur, "GetSuperStruct")
        end
        return false
    end
    local scope = env or _G
    if not scope or scope.StaticFindObject == nil then return false end
    local targetClass
    if isPawnCheck then
        if not Actor.valid(cachedPawnClass) and not pawnClassLookedUp then
            pawnClassLookedUp = true
            cachedPawnClass = lookup(scope, classPath)
        end
        targetClass = cachedPawnClass
    else
        if not Actor.valid(cachedWorldSettingsClass) and not worldSettingsClassLookedUp then
            worldSettingsClassLookedUp = true
            cachedWorldSettingsClass = lookup(scope, classPath)
        end
        targetClass = cachedWorldSettingsClass
    end
    return Actor.valid(targetClass) and Actor.call(object, "IsA", targetClass) == true
end

local function unwrapWeakObject(item)
    item = unwrapParam(item)
    if Actor.valid(item) then return item end
    if item ~= nil then
        local ok, resolved = pcall(invoke, item, "Get")
        if ok then
            resolved = unwrapParam(resolved)
            if Actor.valid(resolved) then return resolved end
        end
    end
end

local function releaseExternalComponent(comp)
    comp = unwrapParam(comp)
    if not Actor.valid(comp) then return false end
    Actor.invoke(comp, "Stop")
    Actor.invoke(comp, "DeactivateImmediate")
    Actor.invoke(comp, "Deactivate")
    Actor.invoke(comp, "SetRenderingEnabled", false)
    Actor.invoke(comp, "SetVisibility", false, true)
    Actor.invoke(comp, "SetHiddenInGame", true, true)
    Actor.invoke(comp, "ReleaseToPool")
    if Actor.call(comp, "IsVisible") == true or Actor.call(comp, "IsActive") == true then
        Actor.invoke(comp, "K2_DestroyComponent", comp)
    end
    return true
end

-- Shift Up spawns character body auras (e.g. M_RavenBeast NS_A_BaseFX_1), looping audio, and Show
-- decals with Outer = WorldSettings attached under RootComponent/Mesh, or registered in
-- RegisterFXSystemArray / MeshInfoList.OriginFXSystemArray. K2_DestroyActor alone detaches them
-- and leaves active VFX floating on the map forever; release them explicitly before destruction.
function Actor.releaseExternalComponents(object, env)
    if not Actor.valid(object) then return 0 end
    local ownAddr = address(object)
    local released, visitedCount = 0, 0
    local visited = {}

    local function walkScene(comp, depth)
        comp = unwrapParam(comp)
        if not Actor.valid(comp) or depth > 5 or visitedCount >= 128 then return end
        local key = address(comp) or comp
        if visited[key] then return end
        visited[key] = true
        visitedCount = visitedCount + 1
        local n = Actor.call(comp, "GetNumChildrenComponents")
        if type(n) ~= "number" or n <= 0 then return end
        for idx = math.min(n, 96) - 1, 0, -1 do
            local child = unwrapParam(Actor.call(comp, "GetChildComponent", idx))
            if Actor.valid(child) then
                walkScene(child, depth + 1)
                local owner = unwrapParam(Actor.call(child, "GetOwner"))
                local ownerValid = Actor.valid(owner)
                local ownerAddr = ownerValid and address(owner) or nil
                local external = not ownerValid or (ownAddr ~= nil and ownerAddr ~= ownAddr) or (ownAddr == nil and owner ~= object)
                if external then
                    local isOtherPawn = ownerValid and isObjectOfEngineClass(owner, "Pawn", PAWN_CLASS_PATH, env, true)
                    if not isOtherPawn then
                        releaseExternalComponent(child)
                        released = released + 1
                        if ownerValid and not isObjectOfEngineClass(owner, "WorldSettings", WORLD_SETTINGS_CLASS_PATH, env, false) then
                            local attachParent = unwrapParam(Actor.call(owner, "GetAttachParentActor"))
                            local parentMatches = Actor.valid(attachParent)
                                and ((ownAddr ~= nil and address(attachParent) == ownAddr) or attachParent == object)
                            if parentMatches then
                                Actor.invoke(owner, "SetActorHiddenInGame", true)
                                Actor.invoke(owner, "K2_DestroyActor")
                            end
                        end
                    end
                end
            end
        end
    end

    walkScene(Actor.call(object, "K2_GetRootComponent"), 1)

    pcall(function()
        local reg = unwrapParam(Actor.get(object, "RegisterFXSystemArray"))
        if reg and (type(reg) == "table" or Actor.valid(reg)) then
            local count = type(reg.GetArrayNum) == "function" and reg:GetArrayNum() or #reg
            for i = 1, math.min(count or 0, 32) do
                local fx = unwrapWeakObject(reg[i])
                if fx and releaseExternalComponent(fx) then released = released + 1 end
            end
        end
    end)

    pcall(function()
        local infoList = unwrapParam(Actor.get(object, "MeshInfoList"))
        if infoList and (type(infoList) == "table" or Actor.valid(infoList)) then
            local infoCount = type(infoList.GetArrayNum) == "function" and infoList:GetArrayNum() or #infoList
            for i = 1, math.min(infoCount or 0, 16) do
                local item = unwrapParam(infoList[i])
                local itemOk = type(item) == "table" or (Actor.valid(item) and Actor.call(item, "IsMappedToObject") ~= false)
                local fxArr = itemOk and unwrapParam(item.OriginFXSystemArray) or nil
                if fxArr and (type(fxArr) == "table" or Actor.valid(fxArr)) then
                    local fxCount = type(fxArr.GetArrayNum) == "function" and fxArr:GetArrayNum() or #fxArr
                    for j = 1, math.min(fxCount or 0, 16) do
                        local fx = unwrapWeakObject(fxArr[j])
                        if fx and releaseExternalComponent(fx) then released = released + 1 end
                    end
                end
            end
        end
    end)

    return released
end

function Actor.destroy(object, env)
    if not Actor.valid(object) then return true end
    Actor.releaseExternalComponents(object, env)
    local ok, result = Actor.invoke(object, "K2_DestroyActor")
    return ok and result ~= false
end

-- CH_M_NA_961.uasset (build 26123051) FSkeletalMaterial layout:
--   [0] Hongryeon_01             -> MI_CH_M_NA_961_01   (inner bodysuit & scabbard, 0 hat bones)
--   [1] Basebody                 -> MI_CH_M_NA_961_Skin (body skin, 0 hat bones)
--   [2] Hongryeon_03             -> MI_CH_M_NA_961_03   (outer coat, sleeves & boots, 0 hat bones)
--   [3] fur                      -> MI_CH_M_NA_961_Fur  (hat fur trim, 18/18 hat bones)
--   [4] CH_P_EVE_Hongryeon_01_02 -> MI_CH_M_NA_961_02   (bamboo hat & chin straps, 30/31 hat bones)
--   [5] HR                       -> MI_CH_M_NA_961_Hair (full hair rig, 0 hat bones)
local SCARLET_HAT_SLOTS = {"CH_P_EVE_Hongryeon_01_02", "fur", "MI_CH_M_NA_961_02", "MI_CH_M_NA_961_Fur"}
local SCARLET_HAT_MATERIALS = {MI_CH_M_NA_961_02 = true, MI_CH_M_NA_961_Fur = true}
local SCARLET_COAT_SLOTS = {"Hongryeon_03", "MI_CH_M_NA_961_03"}
local SCARLET_COAT_MATERIALS = {MI_CH_M_NA_961_03 = true}

local function resolveMaterialSlots(mesh, env, slotNames, materialSet)
    local slots, seen = {}, {}
    if env and env.FName ~= nil then
        for _, slotName in ipairs(slotNames) do
            local ok, fname = pcall(env.FName, slotName)
            local idx = ok and fname and Actor.call(mesh, "GetMaterialIndex", fname)
            if type(idx) == "number" and idx >= 0 and not seen[idx] then
                seen[idx] = true
                slots[#slots + 1] = idx
            end
        end
    end
    if #slots == 0 then
        local count = Actor.call(mesh, "GetNumMaterials")
        if type(count) == "number" and count > 0 and count <= 32 then
            for idx = 0, count - 1 do
                local mat = Actor.call(mesh, "GetMaterial", idx)
                local matName = mat and Actor.call(mat, "GetFName")
                if type(matName) ~= "string" and matName ~= nil then
                    local ok, text = pcall(invoke, matName, "ToString")
                    matName = ok and text or nil
                end
                if type(matName) == "string" and materialSet[matName] and not seen[idx] then
                    seen[idx] = true
                    slots[#slots + 1] = idx
                end
            end
        end
    end
    return slots
end

function Actor.setScarletHatHidden(object, hidden, env, state)
    local hide = hidden == true
    if not hide and (not state or not state.hidden) then return true end
    local mesh = validOr(Actor.get(object, "Mesh"), Actor.call(object, "GetSBSkeletalMeshComponent", 0))
    if not Actor.valid(mesh) then return true, "mesh_unavailable" end
    local lods = Actor.call(mesh, "GetNumLODs")
    if type(lods) ~= "number" or lods < 1 then lods = 1 elseif lods > 8 then lods = 8 end
    if hide and (not state or not state.coatRepaired) then
        local coatSlots = resolveMaterialSlots(mesh, env, SCARLET_COAT_SLOTS, SCARLET_COAT_MATERIALS)
        for _, coatIdx in ipairs(coatSlots) do
            for lod = 0, lods - 1 do
                Actor.invoke(mesh, "ShowMaterialSection", coatIdx, -1, true, lod)
            end
        end
        if state then state.coatRepaired = true end
    end
    local slots = state and state.slots
    if not slots then
        slots = resolveMaterialSlots(mesh, env, SCARLET_HAT_SLOTS, SCARLET_HAT_MATERIALS)
        if state then state.slots = slots end
    end
    if #slots == 0 then
        if state then state.hidden = false end
        return true, "hat_slots_absent"
    end
    for _, matIdx in ipairs(slots) do
        for lod = 0, lods - 1 do
            -- Pass SectionIndex = -1 so LODMaterialMap on lower LODs never overwrites MaterialID.
            Actor.invoke(mesh, "ShowMaterialSection", matIdx, -1, not hide, lod)
        end
    end
    if state then state.hidden = hide end
    return true
end

local function objectNameText(object)
    if not Actor.valid(object) then return nil end
    local fname = Actor.call(object, "GetFName")
    if type(fname) == "string" and fname ~= "" then return fname end
    if fname ~= nil then
        local ok, text = pcall(invoke, fname, "ToString")
        if ok and type(text) == "string" and text ~= "" then return text end
    end
    local full = Actor.call(object, "GetFullName")
    if type(full) == "string" and full ~= "" then return full end
end

local function materialHasToken(material, tokens)
    local cur = material
    for _ = 1, 4 do
        if not Actor.valid(cur) then return false end
        local name = objectNameText(cur)
        if name then
            for _, token in ipairs(tokens) do
                if name:find(token, 1, true) then return true end
            end
        end
        cur = Actor.get(cur, "Parent")
    end
    return false
end

local SCARLET_TRANS_TOKENS = {"ScarletMAT_Trans"}
local SCARLET_GLOW_DECAL_TOKENS = {"ObjDecal_RimLight", "ObjDecal_Blink", "MI_D_ObjDecal"}
local SCARLET_DEFAULT_EMISSIVE = 3.0
local DECAL_CLASS_PATH = "/Script/Engine.DecalComponent"
local cachedDecalClass
local decalClassLookedUp = false

local function arrayCount(arr)
    arr = unwrapParam(arr)
    if type(arr) == "table" then
        return type(arr.GetArrayNum) == "function" and arr:GetArrayNum() or #arr, arr
    end
    if Actor.valid(arr) and type(arr.GetArrayNum) == "function" then
        return arr:GetArrayNum(), arr
    end
    return nil, nil
end

local function findOriginMaterials(object, mesh)
    for _, owner in ipairs({mesh, object}) do
        local direct = unwrapParam(Actor.get(owner, "OriginMaterials"))
        local count, validArr = arrayCount(direct)
        if count and count > 0 then return validArr, count end
    end
    local infoList = unwrapParam(Actor.get(object, "MeshInfoList"))
    local listCount, validList = arrayCount(infoList)
    if not listCount or listCount <= 0 then return nil, 0 end
    local meshAddr = address(mesh)
    local fallbackArr, fallbackCount
    local ok, foundArr, foundCount = pcall(function()
        for i = 1, math.min(listCount, 8) do
            local entry = unwrapParam(validList[i])
            local entryOk = type(entry) == "table" or (Actor.valid(entry) and Actor.call(entry, "IsMappedToObject") ~= false)
            if entryOk then
                local originsCount, originsArr = arrayCount(entry.OriginMaterials)
                if originsCount and originsCount > 0 then
                    local comp = unwrapParam(entry.MeshComponent)
                    local compAddr = Actor.valid(comp) and address(comp) or nil
                    if (meshAddr and compAddr and compAddr == meshAddr) or (not meshAddr and comp == mesh) then
                        return originsArr, originsCount
                    end
                    if not fallbackArr and (entry.MeshSlot == 0 or i == 1) then
                        fallbackArr, fallbackCount = originsArr, originsCount
                    end
                end
            end
        end
    end)
    if ok and foundArr then return foundArr, foundCount end
    return fallbackArr, fallbackCount or 0
end

local function cleanGlowDecal(decal)
    decal = unwrapParam(decal)
    if not Actor.valid(decal) then return end
    local decalMat = validOr(Actor.call(decal, "GetDecalMaterial"), Actor.get(decal, "DecalMaterial"))
    if materialHasToken(decalMat, SCARLET_GLOW_DECAL_TOKENS) then
        Actor.invoke(decal, "SetVisibility", false, false)
        Actor.invoke(decal, "SetHiddenInGame", true, false)
        Actor.invoke(decal, "K2_DestroyComponent", decal)
    end
end

-- Pooled CH_M_NA_961 instances that died mid-skill (BlinkCut, BlinkCombo, KickStamp, AreaSlash,
-- Swing) can retain aborted Show artifacts: pink rimlight/blink UDecalComponents, elevated
-- EmissiveBright (> stock 3.0), or temporary MI_D_ScarletMAT_Trans_01 slot swaps.
-- Clean them on retire and reclaim (note: UE4SS FName is callable userdata, so check ~= nil).
function Actor.cleanScarletVisuals(object, env)
    if not Actor.valid(object) then return false end
    local mesh = validOr(Actor.get(object, "Mesh"), Actor.call(object, "GetSBSkeletalMeshComponent", 0))
    if env and env.FName ~= nil then
        local ok, emissive = pcall(env.FName, "EmissiveBright")
        if ok and emissive then
            local current = Actor.call(object, "GetGlobalMaterialScalarParameterValue", emissive)
            if type(current) == "number" and current > SCARLET_DEFAULT_EMISSIVE + 0.01 then
                Actor.invoke(object, "SetGlobalMaterialScalarParameterValue", emissive, SCARLET_DEFAULT_EMISSIVE)
                if Actor.valid(mesh) then
                    Actor.invoke(mesh, "SetScalarParameterValueOnMaterials", emissive, SCARLET_DEFAULT_EMISSIVE)
                end
            end
        end
    end
    if not Actor.valid(mesh) then return true end
    local slotCount = Actor.call(mesh, "GetNumMaterials")
    if type(slotCount) == "number" and slotCount > 0 then
        local origins, originsCount = findOriginMaterials(object, mesh)
        local limit = math.min(slotCount, 32)
        for idx = 0, limit - 1 do
            local currentMat = unwrapParam(Actor.call(mesh, "GetMaterial", idx))
            if materialHasToken(currentMat, SCARLET_TRANS_TOKENS) and origins and idx + 1 <= originsCount then
                local okItem, candidate = pcall(function() return unwrapParam(origins[idx + 1]) end)
                if okItem and Actor.valid(candidate) then
                    Actor.invoke(mesh, "SetMaterial", idx, candidate)
                end
            end
        end
    end
    local decalQueried = false
    if env and env.StaticFindObject ~= nil then
        if not Actor.valid(cachedDecalClass) and not decalClassLookedUp then
            decalClassLookedUp = true
            cachedDecalClass = lookup(env, DECAL_CLASS_PATH)
        end
        if Actor.valid(cachedDecalClass) then
            local ok, decals = Actor.invoke(object, "K2_GetComponentsByClass", cachedDecalClass)
            if ok and decals then
                local count, validDecals = arrayCount(decals)
                if count then
                    decalQueried = true
                    pcall(function()
                        for i = 1, math.min(count, 32) do
                            cleanGlowDecal(validDecals[i])
                        end
                    end)
                end
            end
        end
    end
    if not decalQueried then
        local childCount = Actor.call(mesh, "GetNumChildrenComponents")
        if type(childCount) == "number" and childCount > 0 then
            for idx = 0, math.min(childCount, 64) - 1 do
                cleanGlowDecal(Actor.call(mesh, "GetChildComponent", idx))
            end
        end
    end
    return true
end

function Actor.setUntargetableFlag(object, untargetable, state)
    if not Actor.valid(object) then return false end
    local flag = untargetable == true
    if flag then
        if state and not state.applied then
            local current = Actor.get(object, "bDisableLockonTarget")
            if type(current) == "boolean" then state.savedDisableLockon = current end
        end
        pcall(function() object.bDisableLockonTarget = true end)
        if state then state.applied = true end
    elseif state and state.applied then
        local original = type(state.savedDisableLockon) == "boolean" and state.savedDisableLockon or false
        pcall(function() object.bDisableLockonTarget = original end)
        state.applied, state.savedDisableLockon = nil, nil
    end
    return true
end

local function syncExternalSceneVisibility(object, hidden, env)
    if not Actor.valid(object) then return end
    local ownAddr = address(object)
    local show = not hidden
    local visited, visitedCount = {}, 0
    local function walk(comp, depth)
        comp = unwrapParam(comp)
        if not Actor.valid(comp) or depth > 4 or visitedCount >= 128 then return end
        local key = address(comp) or comp
        if visited[key] then return end
        visited[key] = true
        visitedCount = visitedCount + 1
        local n = Actor.call(comp, "GetNumChildrenComponents")
        if type(n) ~= "number" or n <= 0 then return end
        for idx = 0, math.min(n, 96) - 1 do
            local child = unwrapParam(Actor.call(comp, "GetChildComponent", idx))
            if Actor.valid(child) then
                walk(child, depth + 1)
                local owner = unwrapParam(Actor.call(child, "GetOwner"))
                local ownerValid = Actor.valid(owner)
                local ownerAddr = ownerValid and address(owner) or nil
                local external = not ownerValid or (ownAddr ~= nil and ownerAddr ~= ownAddr) or (ownAddr == nil and owner ~= object)
                if external then
                    local isOtherPawn = ownerValid and isObjectOfEngineClass(owner, "Pawn", PAWN_CLASS_PATH, env, true)
                    if not isOtherPawn then
                        Actor.invoke(child, "SetRenderingEnabled", show)
                        Actor.invoke(child, "SetHiddenInGame", hidden, false)
                        Actor.invoke(child, "SetVisibility", show, false)
                    end
                end
            end
        end
    end
    walk(Actor.call(object, "K2_GetRootComponent"), 1)
end

function Actor.visibility(object, hidden, env)
    local called, result = Actor.invoke(object, "SetActorHiddenInGame", hidden)
    local collisionCalled, collisionResult = Actor.invoke(object, "SetActorEnableCollision", not hidden, false)
    if not called or result == false then return false, "visibility_failed" end
    if not collisionCalled or collisionResult == false then return false, "collision_failed" end
    local enabled = Actor.call(object, "GetActorEnableCollision")
    if enabled ~= (not hidden) then return false, "collision_failed" end
    if Actor.hidden(object) ~= hidden then return false, "visibility_failed" end
    syncExternalSceneVisibility(object, hidden, env)
    return true
end

return Actor
