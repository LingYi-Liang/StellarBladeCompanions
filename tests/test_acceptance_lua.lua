-- Compile the exact payloads before a real lab submission.
assert(loadfile("tools/acceptance/export.lua"))
assert(loadfile("tools/acceptance/scene.lua"))

package.path = "runtime/Scripts/?.lua;" .. package.path
local Json = require("sc_json")
local Roster = require("sc_roster")

local function vector(x, y)
    return {X = x, Y = y or 0, Z = 0}
end

local function valid()
    return true
end

local time, targets = 0, {}
local origin = vector(0)
local eve = {
    IsValid = valid, GetAddress = function() return "eve" end, position = origin,
    K2_GetActorLocation = function(self) return self.position end,
    GetVelocity = function() return vector(0) end,
    SetMoveToTargetLocation = function(_, target)
        targets[#targets + 1] = {position = target, time = time}
    end,
}
local nativeWorld = {IsValid = valid, GetAddress = function() return "world" end}
local controller = {IsValid = valid, GetControlRotation = function() return {Yaw = 0} end}
local current = {worldKey = "world", pawn = eve, controller = controller}
local entries, instances = {}, {}
for _, id in ipairs(Roster.order) do
    local actor = {
        IsValid = valid, K2_GetActorLocation = function(self) return self.position end,
        GetWorld = function() return nativeWorld end,
        Tags = {{ToString = function() return "StellarCompanions:" .. id end}},
        GetAddress = function() return id end,
        GetVelocity = function(self) return self.velocity end,
        position = vector(0, 220), velocity = vector(0),
    }
    entries[id] = {actor = actor, uid = id, installed = "passive", moveRequests = 9, lastTeleport = -math.huge}
    instances[id] = {entry = entries[id], actor = actor}
end

local registry = "__StellarCompanionsAcceptance"
local state = {
    token = "acceptance", worldKey = "world", pawn = eve, origin = origin, instances = instances,
    route = {{position = vector(1200), yaw = 0}, {position = origin, yaw = 180}},
}
local manager = {entries = entries, active = {}}
local sample, result
local env = setmetatable({
    _G = {[registry] = state}, args = {action = "follow", token = "acceptance", world = "world"},
    sc = {world = {get = function() return current end, state = function() return "playable" end},
        companions = manager, perf = {snapshot = function() return {} end}},
    every = function(ms, fn) assert(ms == 100); sample = fn end,
    keep = function() end, value = function(data) result = data end, done = function() end,
}, {__index = _G})
local function run()
    assert(loadfile("tools/acceptance/scene.lua", "t", env))()
end

run()
for ms = 100, 26000, 100 do
    time = ms
    local leg = targets[#targets]
    local step = time - leg.time
    local distance = math.min(1200, step * 0.5)
    eve.position = vector(#targets == 1 and distance or 1200 - distance)
    for index, id in ipairs(Roster.order) do
        local entry = entries[id]
        local moving = step >= index * 100 and step <= 2400
        if step == index * 100 then entry.moveRequests = entry.moveRequests + 1 end
        entry.actor.velocity = vector(moving and 500 or 0)
        entry.actor.position = vector(eve.position.X, 200 + 30 * index)
    end
    if sample(time) then break end
end
assert(result and result.passed and #targets == 2)
assert(targets[1].position.X == 1200 and targets[2].position.X == 0)
assert(targets[2].time == 6500 and time == 13000)
for index, id in ipairs(Roster.order) do
    local member = result.companions[id]
    assert(member.maxDistance == 200 + 30 * index and member.requests == 2)
    assert(#member.stops == 2 and member.stops[1].distance == member.maxDistance)
    assert(member.stops[2].cameraAngle == 90)
    assert(member.startDelaysMs[1] == (index - 1) * 100)
    assert(member.startDelaysMs[2] == (index - 1) * 100)
end
assert(Json.decode(Json.encode(result)).passed)

-- The speed job reads each instance before and after a gap forces a chase.
state.nav = {
    IsValid = valid, NavigationRaycast = function() return false end,
    K2_ProjectPointToNavigation = function(_, _, point, out)
        out.ProjectedLocation = point
        return true
    end,
}
state.groundHeight = 0
eve.K2_TeleportTo = function(self, point) self.position = point; return true end
for _, id in ipairs(Roster.order) do
    local entry = entries[id]
    entry.def = Roster.select(id)
    entry.originalRunSpeed = entry.def.runSpeed - 20
    entry.actor.CharacterMovement = {IsValid = valid, MaxRunSpeedOverride = entry.def.runSpeed}
end
env.args.action = "speed"
run()
for _, entry in pairs(entries) do entry.actor.CharacterMovement.MaxRunSpeedOverride = entry.def.catchSpeed end
assert(sample(100) == nil)
for _, entry in pairs(entries) do entry.actor.CharacterMovement.MaxRunSpeedOverride = entry.def.runSpeed end
assert(sample(200) and result.passed)
for id, entry in pairs(entries) do
    local member = result.companions[id]
    assert(member.initialSpeed == entry.def.runSpeed and member.catchupSpeed == entry.def.catchSpeed)
end

-- The pool has already invalidated this actor, so only verified pre-return
-- readback can support a positive restoration result.
local departed = instances.tachy
entries.tachy = nil
departed.actor.IsValid = function() return false end
departed.entry.originalRunSpeed, departed.entry.runSpeed = 500, 500
env.args = {action = "dismissed", token = "acceptance", world = "world", id = "tachy", verifySpeed = true}
run()
assert(result.passed and result.instanceGone and result.speedRestored)
assert(result.speedReadback == "before_pool_return" and result.runSpeed == 500)

-- Exercise the actual combat payload, including its marked fixture and receiver hook.
local function combatCase(scenario)
    local entry, dummy = entries.raven
    local unit = entry.actor
    entry.installed, entry.skills = "assist", {"verified-move"}
    eve.position, unit.position = vector(0), vector(400)
    unit.skill, unit.bHidden = false, false
    unit.IsRunningSkill = function(self) return self.skill end
    unit.GetLastMoveType = function() return 5 end  -- remains set even while idle
    state.fixtures = {}
    env.args = {action = "combat", token = state.token, world = "world", id = "raven"}
    env._G.StaticFindObject = function()
        return {IsValid = valid, FindRow = function() return {ID = 40010} end}
    end
    local hit, task, watch
    env.RegisterHook = function(_, fn) hit = fn; return 1, 2 end
    env.sc.loop = {trackHook = function() return {} end, dropHook = function() return true end}
    env.kit = {full = function() return "fixture" end}
    env.after = function(_, fn) task = fn end
    env.sc.companions.native = {
        watchSpawn = function(_, _, where) watch = {point = where}; return watch end,
        request = function(_, def, _, where)
            assert(def.characterId == 40010 and where ~= nil)
            dummy = {
                Tags = {}, IsValid = function(self) return not self.gone end,
                GetWorld = function() return nativeWorld end, GetAddress = function() return "dummy" end,
                K2_GetActorLocation = function() return where end,
            }
            watch[1] = dummy
            return true
        end,
        rememberSpawn = function(_, _, claimed) assert(claimed == dummy) end,
        finishSpawn = function(_, _, buffer) assert(buffer == watch) end,
    }
    result = nil
    run()
    assert(task and task() == nil)
    unit.position = dummy:K2_GetActorLocation()
    sample(100)
    if scenario == "hit" then
        -- The hook can deliver a different Lua wrapper at the same native address.
        hit({get = function() return {IsValid = valid, GetAddress = eve.GetAddress} end}, {get = function() return 1 end})
        sample(200)
        assert(result and not result.passed and result.eveCrowdControl == 1)
        return
    end
    if scenario == "blink" then
        unit.bHidden, unit.skill = true, true
        for ms = 200, 2300, 100 do sample(ms) end
        assert(not result, "a verified, in-world actor may be hidden throughout its native skill")
        unit.bHidden, unit.skill = false, false
    end
    dummy.bHidden = true
    sample(2400)
    sample(3100)
    assert(not result, "a hidden dummy alone cannot prove a kill")
    dummy.gone = true
    sample(3200)
    sample(3800)
    assert(result and result.dummyRemoved and result.approached)
    assert(result.passed == (scenario == "blink") and result.attacked == (scenario == "blink"))
end
combatCase("stale move")
combatCase("blink")
combatCase("hit")
