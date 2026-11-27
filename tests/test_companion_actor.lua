package.path = "runtime/Scripts/?.lua;" .. package.path
local Actor = require("sc_companion_actor")

local function object(fields)
    rawset(fields, "IsValid", function(self) return not self.invalid end)
    return fields
end

local goal = object({})
local nativeCalls = 0
local controller = object({
    MoveToActor = function(self, ...)
        assert(self:IsValid() and select("#", ...) == 7)
        local target, radius, overlap, pathfind, strafe, filter, project = ...
        assert(target == goal and radius == 370)
        assert(overlap == true and pathfind == true and strafe == true and filter == nil and project == true)
        nativeCalls = nativeCalls + 1
        return 2
    end,
    GetMoveStatus = function(self) return self.status or 3 end,
    StopMovement = function(self) self.status = 0 end,
})
local controllerReads = 0
local movement = object({MaxRunSpeedOverride = 150})
local actor = object({
    CharacterMovement = movement,
    GetController = function()
        controllerReads = controllerReads + 1
        return controller
    end,
})
local point = {X = 1, Y = 2, Z = 3}
local pointCalls, lookups = 0, 0
local helper = object({SimpleMoveToLocation = function(self, ctrl, target)
    assert(self:IsValid() and ctrl == controller)
    assert(target.X == point.X and target.Y == point.Y and target.Z == point.Z)
    pointCalls = pointCalls + 1
end})
local adapter = Actor.new({StaticFindObject = function(path)
    assert(path == "/Script/AIModule.Default__AIBlueprintHelperLibrary")
    lookups = lookups + 1
    return helper
end})

assert(Actor.moveToActor(actor, goal, 370) == 2 and nativeCalls == 1)
assert(Actor.moveStatus(actor) == 3 and Actor.stopMove(actor) and Actor.moveStatus(actor) == 0)
assert(adapter:moveToPoint(actor, point) and adapter:moveToPoint(actor, point))
assert(controllerReads == 1 and pointCalls == 2 and lookups == 1)

local value, reason, component = Actor.runSpeed(actor)
assert(value == 150 and reason == nil and component == movement)
assert(Actor.setRunSpeed(actor, 560) == 560 and movement.MaxRunSpeedOverride == 560)
assert(Actor.setRunSpeed(actor, value) == 150 and movement.MaxRunSpeedOverride == 150)

local readonly = object(setmetatable({}, {
    __index = {MaxRunSpeedOverride = 150},
    __newindex = function() end,
}))
local _, mismatch = Actor.setRunSpeed(object({CharacterMovement = readonly}), 560)
assert(mismatch == "run_speed_readback_mismatch")

goal.invalid, helper.invalid, movement.invalid = true, true, true
local function fails(result, failure)
    assert(result == nil and type(failure) == "string")
end
fails(Actor.moveToActor(actor, goal, 370))
fails(adapter:moveToPoint(actor, point))
fails(Actor.runSpeed(actor))
fails(Actor.setRunSpeed(actor, 560))
assert(nativeCalls == 1 and pointCalls == 2 and lookups == 1)

controller.invalid = true
fails(Actor.moveStatus(actor))
fails(Actor.stopMove(actor))
actor.invalid = true
fails(Actor.moveStatus(actor))
fails(Actor.runSpeed(actor))
Actor.forgetController(actor)


do
    -- Placement stays on EVE's floor and needs a full, short path to her.
    local floorOf, partial = {}, {}
    local function obj(fields) fields.IsValid = function(self) return not self.invalid end; return fields end
    local nav = obj({
        K2_ProjectPointToNavigation = function(_, pawn, probe, out, _, _, extent)
            local key = math.floor(probe.X) .. "," .. math.floor(probe.Y)
            out.ProjectedLocation = {X = probe.X, Y = probe.Y, Z = extent.Z == 200 and 0 or (floorOf[key] or 0)}
            return true
        end,
        FindPathToLocationSynchronously = function(_, pawn, from, to)
            local key = math.floor(from.X) .. "," .. math.floor(from.Y)
            local length = math.sqrt((from.X - to.X)^2 + (from.Y - to.Y)^2)
            return obj({IsPartial = function() return partial[key] == true end, GetPathLength = function() return length end})
        end,
    })
    local roster = {order = {"a", "b"}, a = {id = "a", slotAngle = 180, slotRadius = 300},
        b = {id = "b", slotAngle = 90, slotRadius = 300}}
    local placer = Actor.new({StaticFindObject = function() return nav end}, roster)
    placer:resolveNavigation()
    local pawn = obj({K2_GetActorLocation = function() return {X = 0, Y = 0, Z = 90} end,
        K2_GetActorRotation = function() return {Yaw = 0} end})
    local ctx = {pawn = pawn, controller = obj({})}
    -- The first slot (behind EVE) lands one floor down; the second (to her side) is fine.
    floorOf["-300,0"] = -400
    local spot = assert(placer:placement(roster.a, ctx, false))
    assert(math.abs(spot.X) < 1 and math.abs(spot.Y - 300) < 1 and spot.Z == 90, "a point on another floor is skipped")
    -- A partial path disqualifies a point even on the same floor.
    floorOf["-300,0"] = nil
    partial["-300,0"] = true
    spot = assert(placer:placement(roster.a, ctx, false))
    assert(math.abs(spot.Y - 300) < 1, "a partial path is skipped")
end

do
    -- A class that fails to load is not loaded again in the same session.
    local loads = 0
    local env = {StaticFindObject = function() return nil end, LoadAsset = function() loads = loads + 1 end}
    local finder = Actor.new(env, {order = {}})
    local def = {classPath = "/Game/Missing/CH_X.CH_X_C"}
    assert(finder:resolveClass(def, true) == nil and loads == 2)
    assert(finder:resolveClass(def, true) == nil and loads == 2, "missing class is remembered")
end

do
    local roster = require("sc_roster")
    local lookups, loads, classes = {}, {}, {}
    local env = {
        StaticFindObject = function(path)
            lookups[path] = (lookups[path] or 0) + 1
            return classes[path]
        end,
        LoadAsset = function(path)
            loads[path] = (loads[path] or 0) + 1
            classes[path] = object({})
        end,
    }
    local finder = Actor.new(env, roster)
    local forms = {roster.select("scarlet"), roster.select("tachy", "infected"), roster.select("raven", "beast")}
    for _, def in ipairs(forms) do
        local path = def.classPath
        assert(finder:resolveClass(def, false) == nil)
        assert(finder:resolveClass(def, true) and loads[path] == 1 and lookups[path] == 3)
        classes[path].invalid = true -- Availability survives collection of the class wrapper.
        assert(finder:resolveClass(def, true) and loads[path] == 1 and lookups[path] == 3)
    end
    local reloaded = Actor.new(env, roster, nil, finder.classes)
    for _, def in ipairs(forms) do
        assert(reloaded:resolveClass(def, true) and loads[def.classPath] == 1 and lookups[def.classPath] == 3)
    end
end

do
    local callbacks, registrations = {}, 0
    local env = {NotifyOnNewObject = function(path, callback)
        assert(not callbacks[path], "Duplicate notification registration")
        callbacks[path], registrations = callback, registrations + 1
    end}
    local watcher = Actor.new(env)
    local raven = {classPath = "/Game/Raven.Raven_C"}
    local beast = {classPath = "/Game/Beast.Beast_C"}
    local constructed = setmetatable({}, {__index = function() error("Object not yet initialized") end})
    local first = watcher:watchSpawn(raven)
    callbacks[raven.classPath](constructed)
    assert(#first == 1 and first[1] == constructed and registrations == 1)

    local reloaded = Actor.new(env, nil, watcher.spawnWatchers)
    callbacks[raven.classPath](constructed)
    assert(#first == 2, "A pending spawn keeps its notification buffer on soft reload")
    reloaded:finishSpawn(raven, first)
    callbacks[raven.classPath](constructed)
    assert(#first == 2, "Unowned construction events are ignored")

    local second = reloaded:watchSpawn(raven)
    local other = reloaded:watchSpawn(beast)
    reloaded:finishSpawn(raven, first)
    callbacks[raven.classPath](constructed)
    assert(registrations == 2 and #second == 1 and second[1] == constructed and #other == 0)
    callbacks[beast.classPath](constructed)
    assert(#other == 1 and other[1] == constructed)

    local unsupported = Actor.new({})
    local absent = unsupported:watchSpawn(raven)
    unsupported:finishSpawn(raven, absent)
    assert(#absent == 0)
end

print("companion actor adapters passed")
