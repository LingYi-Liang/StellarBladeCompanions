package.path = "runtime/Scripts/?.lua;" .. package.path
local Follow = require("sc_follow")

local function point(x, y, z)
    return {X = x, Y = y or 0, Z = z or 0}
end

local function fixture()
    return Follow.new(), {
        now = 0, slot = 0, position = point(0), speed2 = 0, moveType = 0, moveStatus = 0,
        eve = point(0), eveVelocity = point(100), yaw = 0,
        battleMode = "assist", installed = "assist",
        settings = {follow = "near", sprint = true, regroup = true},
    }
end

local function expectMove(follow, observation, radius)
    local status, actions = follow:step(observation)
    assert(status == "following" and #actions == 1)
    assert(actions[1].name == "moveToActor" and actions[1].argument == radius)
    return actions[1]
end

do
    local f, o = fixture()
    o.settings.follow, o.standAngle, o.eveVelocity = "far", 140, point(0)
    o.battleMode, o.installed = "passive", "passive"
    f:step(o)
    o.now = 1
    local _, actions = f:step(o)
    assert(#actions == 1 and actions[1].name == "moveToPoint")
    local destination = actions[1].argument
    assert(math.abs(destination.X - 400 * math.cos(math.rad(140))) < 0.00001)
    assert(math.abs(destination.Y - 400 * math.sin(math.rad(140))) < 0.00001)
end

do
    local radii = {near = 220, mid = 300, far = 400}
    for tier, base in pairs(radii) do
        for slot = 0, 2 do
            local f, o = fixture()
            local radius = base + slot * 70
            o.slot, o.settings.follow, o.position = slot, tier, point(radius + 120)
            local state, actions = f:step(o)
            assert(state == "idle" and #actions == 0, "follow starts above R + 120")
            o.position = point(radius + 121)
            local move = expectMove(f, o, radius)
            f:applied(move, true, o.now)
            o.now, o.position, o.moveStatus = 1, point(radius + 30), 3
            state, actions = f:step(o)
            assert(state == "following" and #actions == 0, "native follow retains ownership inside the start gap")
            o.moveStatus = 0
            state, actions = f:step(o)
            assert(state == "idle" and #actions == 0)
        end
    end
end

do
    local f, o = fixture()
    o.position = point(550)
    f:applied(expectMove(f, o, 220), false, o.now)
    o.now = 0.299
    local state, actions = f:step(o)
    assert(state == "following" and #actions == 0, "a refused move still consumes the request interval")
    o.now = 0.3
    f:applied(expectMove(f, o, 220), true, o.now)
    for status = 1, 3 do
        o.now, o.moveStatus = o.now + 1, status
        state, actions = f:step(o)
        assert(state == "following" and #actions == 0, "only an idle path may be reissued")
    end
    o.moveStatus = 0
    expectMove(f, o, 220)
end

do
    local f, o = fixture()
    o.moveStatus = 3
    f:applied({name = "moveToActor"}, true, o.now)
    o.runSpeed, o.catchSpeed, o.originalSpeed, o.speed = 520, 760, 500, 500
    local function checkSpeed(expected)
        local _, actions = f:step(o)
        if expected == nil then
            assert(#actions == 0, "no speed change")
        else
            assert(#actions == 1 and actions[1].name == "setSpeed" and actions[1].argument == expected)
            o.speed = expected
        end
    end
    o.settings.sprint = false
    checkSpeed(520)
    o.settings.sprint = true
    checkSpeed(nil)
    o.position = point(900)
    checkSpeed(nil)
    o.position = point(901)
    checkSpeed(760)
    o.position = point(500)
    checkSpeed(nil)
    o.position = point(499)
    checkSpeed(520)
    o.position = point(901)
    checkSpeed(760)
    o.settings.sprint = false
    checkSpeed(520)
    checkSpeed(nil)
    o.settings.sprint, o.runSpeed, o.catchSpeed = true, nil, nil
    checkSpeed(nil)
end

do
    local f, o = fixture()
    o.position, o.moveType, o.skill = point(550), 5, true
    local state, actions = f:step(o)
    assert(state == "fighting" and #actions == 0)
    o.now, o.moveType, o.skill = 1.999, 0, false
    state, actions = f:step(o)
    assert(state == "fighting" and #actions == 0, "recent attacks inhibit following")
    o.now = 2
    expectMove(f, o, 220)
    o.moveStatus = 3
    state, actions = f:step(o)
    assert(state == "fighting" and #actions == 0, "unowned active path belongs to combat")
    o.moveStatus, o.now = 0, 2.1
    expectMove(f, o, 220)
end

do
    local f, o = fixture()
    o.position, o.moveStatus = point(1500), 3
    local status, actions = f:step(o)
    assert(status == "fighting" and #actions == 0)
    o.position = point(1501)
    status, actions = f:step(o)
    assert(status == "following" and #actions == 2)
    assert(actions[1].name == "installTree" and actions[1].argument == "passive")
    assert(actions[2].name == "moveToActor" and actions[2].argument == 220)
    f:applied(actions[1], false, o.now)
    assert(not f:isRegrouping(), "failed passive-tree install must not start disengagement")
    status, actions = f:step(o)
    assert(actions[1].argument == "passive")
    f:applied(actions[1], true, o.now)
    f:applied(actions[2], true, o.now)
    o.installed, o.position, o.now = "passive", point(701), 0.5
    assert(f:isRegrouping())
    status, actions = f:step(o)
    assert(status == "following" and #actions == 0, "keep passive until returning to 700cm")
    o.position, o.battleMode = point(700), "retaliate"
    status, actions = f:step(o)
    assert(#actions == 0, "keep passive for the regroup hold")
    o.now = 6
    status, actions = f:step(o)
    assert(#actions == 1 and actions[1].name == "installTree" and actions[1].argument == "retaliate")
    f:applied(actions[1], true, o.now)
    assert(not f:isRegrouping())
end

do
    local f, o = fixture()
    o.position = point(550)
    f:applied(expectMove(f, o, 220), false, o.now)
    o.now, o.position, o.moveStatus = 0.1, point(1900), 3
    local _, actions = f:step(o)
    assert(#actions == 1 and actions[1].argument == "passive", "disengaging obeys the movement interval")
    f:applied(actions[1], true, o.now)
    o.installed, o.now = "passive", 0.3
    f:applied(expectMove(f, o, 220), true, o.now)
    o.now = 1
    local state
    state, actions = f:step(o)
    assert(state == "following" and #actions == 0, "the passive tree does not cause repeated path requests")
end

do
    for slot, yawOffset in ipairs({70, -70, 100}) do
        local f, o = fixture()
        o.slot, o.yaw, o.eveVelocity = slot - 1, 20, point(0)
        o.eve, o.position = point(50, 30, 90), point(70, 30, 90)
        f:step(o)
        o.now = 0.999
        local _, actions = f:step(o)
        assert(#actions == 0)
        o.now = 1
        _, actions = f:step(o)
        assert(#actions == 1 and actions[1].name == "moveToPoint")
        local destination = actions[1].argument
        local angle = math.rad(o.yaw + yawOffset)
        local radius = 220 + o.slot * 70
        assert(math.abs(destination.X - (50 + radius * math.cos(angle))) < 0.00001)
        assert(math.abs(destination.Y - (30 + radius * math.sin(angle))) < 0.00001 and destination.Z == 90)
        assert(not f:projected(nil, o.position), "failed projection cannot move")
        assert(not f:projected(point(189, 30, 0), o.position), "projected move below 120cm is skipped")
        assert(f:projected(point(190, 30, 0), o.position))
        -- No native move was sent after the failed projection. Still do not
        -- calculate a second destination until EVE starts and stops again.
        o.now = 5
        _, actions = f:step(o)
        assert(#actions == 0)
        o.now, o.eveVelocity, o.position = 6, point(100), point(600)
        f:applied(expectMove(f, o, radius), true, o.now)
        o.now, o.eveVelocity, o.position = 7, point(0), o.eve
        f:step(o)
        o.now = 8
        _, actions = f:step(o)
        assert(#actions == 1 and actions[1].name == "moveToPoint")
        f:applied(actions[1], true, o.now)
        o.now, o.moveStatus = 9, 3
        local state = f:step(o)
        assert(state == "following" and #actions == 0, "a side step remains owned while in progress")
    end
end

do
    local f, o = fixture()
    o.eveVelocity = point(40)
    f:step(o)
    o.now = 2
    local _, actions = f:step(o)
    assert(#actions == 0, "EVE must stop moving before starting the standing timer")
end

do
    local f, o = fixture()
    o.eveVelocity, o.position = point(20), point(100)
    f:step(o)
    o.now = 1
    local _, actions = f:step(o)
    assert(#actions == 1 and actions[1].name == "moveToPoint", "a drift under 30 cm/s counts as standing still")
end

local function expectWarp(f, o, reason, offscreen)
    local state, actions = f:step(o)
    local warp = actions[#actions]
    assert(state == "regrouping" and warp.name == "warp")
    assert(warp.reason == reason and warp.offscreen == offscreen)
    if o.installed ~= "passive" then
        assert(#actions == 2 and actions[1].name == "installTree" and actions[1].argument == "passive")
    else
        assert(#actions == 1)
    end
    return warp
end

do
    local f, o = fixture()
    o.battleMode, o.installed = "passive", "passive"
    o.position = point(3000)
    f:applied(expectMove(f, o, 220), true, o.now)
    o.now, o.position, o.moveStatus = 0.1, point(3001), 3
    local warp = expectWarp(f, o, "out_of_range", true)
    f:applied(warp, true, o.now)
    o.now, o.position, o.moveStatus = 1, point(100), 0
    local state, actions = f:step(o)
    assert(state == "idle" and #actions == 0, "successful warp only reports regrouping for its survey")
end

do
    local f, o = fixture()
    o.position = point(1500)
    f:applied(expectMove(f, o, 220), true, o.now)
    o.now, o.position, o.moveStatus = 4, point(1400), 3
    local state, actions = f:step(o)
    assert(state == "following" and #actions == 0, "100cm progress restarts the stall window")
    o.now, o.position = 7.999, point(1301)
    state, actions = f:step(o)
    assert(state == "following" and #actions == 0)
    o.now = 8
    expectWarp(f, o, "stalled", true)
    f:pauseMotion()
    state, actions = f:step(o)
    assert(state == "following" and #actions == 0, "pause resets the stall clock and preserves move ownership")
end

do
    local f, o = fixture()
    o.position, o.moveStatus = point(3100), 3
    f:travel(o.now)
    o.now = 0.999
    local state, actions = f:step(o)
    assert(state == "following" and #actions == 1 and actions[1].name == "installTree"
        and actions[1].argument == "passive", "disengage during the travel delay without warping yet")
    o.installed = "passive"
    o.now = 1
    local warp = expectWarp(f, o, "eve_travel", false)
    f:applied(warp, true, o.now)
    o.now, o.position, o.moveStatus = 1.1, point(0), 0
    state, actions = f:step(o)
    assert(state == "idle" and #actions == 1 and actions[1].name == "installTree"
        and actions[1].argument == "assist", "restore command after arriving")
end

do
    local f, o = fixture()
    o.position, o.settings.regroup = point(1100), false
    f:applied(expectMove(f, o, 220), true, o.now)
    o.now, o.moveStatus = 5, 3
    local state, actions = f:step(o)
    assert(state == "following" and #actions == 0, "disabled regroup skips stalled warps")
    o.position = point(3001)
    expectWarp(f, o, "out_of_range", true)
    -- A fast travel still brings the companion along when regroup is off.
    local g, p = fixture()
    p.settings.regroup = false
    g:travel(0)
    assert(g:travelPending())
    p.now = 1
    expectWarp(g, p, "eve_travel", false)
end

do
    local f, o = fixture()
    o.cinematic = true
    local state, actions = f:step(o)
    assert(state == "hidden" and #actions == 1 and actions[1].name == "stopMove")
    f:applied(actions[1], true, o.now)
    o.hidden = true
    state, actions = f:step(o)
    assert(state == "hidden" and #actions == 0)
end

print("follow rules passed")

do
    -- A passive tree never fights, whatever the stale move type or skill state says.
    local f, o = fixture()
    o.installed, o.battleMode = "passive", "passive"
    o.position, o.moveType, o.skill = point(550), 5, true
    expectMove(f, o, 220)
end

do
    -- A move type left at 5 after a skill does not hold the companion once the skill ended.
    local f, o = fixture()
    o.position, o.moveType, o.skill = point(550), 5, false
    expectMove(f, o, 220)
end

do
    -- Without the skill query, only the rising edge of move type 5 counts as an attack.
    local f, o = fixture()
    o.position, o.moveType = point(100), 0
    f:step(o)
    o.now, o.moveType = 0.5, 5
    local state = f:step(o)
    assert(state == "fighting", "rising edge of move type 5 starts the hold")
    o.now, o.position = 2.6, point(550)
    expectMove(f, o, 220)
end

do
    -- Stand angles: the third companion stands at 100 degrees from the camera axis.
    local f, o = fixture()
    o.slot, o.yaw, o.eveVelocity, o.position = 2, 0, point(0), point(10)
    f:step(o)
    o.now = 1
    local _, actions = f:step(o)
    local d = actions[1].argument
    local radius = 220 + 2 * 70
    assert(math.abs(d.X - radius * math.cos(math.rad(100))) < 0.001 and math.abs(d.Y - radius * math.sin(math.rad(100))) < 0.001)
end

do
    -- A side-step in flight is replaced by following as soon as EVE moves away again.
    local f, o = fixture()
    o.eveVelocity, o.position = point(0), point(100)
    f:step(o)
    o.now = 1
    local _, actions = f:step(o)
    assert(actions[1].name == "moveToPoint")
    f:applied(actions[1], true, o.now)
    o.now, o.moveStatus, o.position = 1.5, 3, point(500)
    local state
    state, actions = f:step(o)
    assert(#actions == 0, "EVE still standing: keep walking to the side spot")
    o.now, o.eveVelocity = 2, point(400)
    state, actions = f:step(o)
    assert(state == "following" and #actions == 1 and actions[1].name == "moveToActor", "EVE moving: follow at once")
end

do
    -- While EVE fights, companions stay free within 26 m and do not side-step.
    local f, o = fixture()
    o.eveBattle, o.position = true, point(2600)
    local _, actions = f:step(o)
    assert(#actions == 0, "within the battle roam radius")
    o.position = point(2601)
    expectMove(f, o, 220)
    local g, p = fixture()
    p.eveBattle, p.eveVelocity, p.position = true, point(0), point(100)
    g:step(p)
    p.now = 2
    _, actions = g:step(p)
    assert(#actions == 0, "no side-step during battle")
end

do
    -- A fight on another floor ends: the companion regroups even when close horizontally.
    local f, o = fixture()
    o.position, o.moveStatus = point(300, 0, 500), 3
    local status, actions = f:step(o)
    assert(status == "following" and actions[1].name == "installTree" and actions[1].argument == "passive")
    f:applied(actions[1], true, o.now)
    assert(f:isRegrouping())
    o.installed, o.moveStatus, o.now = "passive", 0, 7
    o.position = point(300, 0, 450)
    _, actions = f:step(o)
    assert(not (actions[1] and actions[1].name == "installTree"), "still a floor apart")
    o.position = point(300, 0, 100)
    _, actions = f:step(o)
    assert(actions[1].name == "installTree" and actions[1].argument == "assist", "back on her level")
end

do
    -- For 3 s after the summon, a boss entrance does not count as a fight.
    local f, o = fixture()
    o.claimedAt, o.now, o.position, o.skill, o.moveType = 0, 1, point(550), true, 5
    local entranceState, entranceActions = f:step(o)
    assert(entranceState == "following" and #entranceActions == 0, "let the real entrance finish")
    o.now, o.skill = 1.25, false
    expectMove(f, o, 220)
    local g, p = fixture()
    p.claimedAt, p.now, p.position, p.skill = 0, 3.1, point(550), true
    local state, actions = g:step(p)
    assert(state == "fighting" and #actions == 0, "after the grace a skill holds the companion")
end

do
    local f, o = fixture()
    o.battleMode, o.installed, o.eveBattle = "passive", "passive", true
    o.position = point(600)
    expectMove(f, o, 220)
end

do
    local f, o = fixture()
    o.battleMode, o.installed = "passive", "passive"
    for i = 0, 24 do
        o.now = i / 4
        o.eve, o.position = point(1100 + 125 * i), point(125 * i)
        local _, actions = f:step(o)
        for _, a in ipairs(actions) do
            assert(a.name ~= "warp", "constant separation between two runners is not a stall")
            if a.name == "moveToActor" then
                f:applied(a, true, o.now)
                o.moveStatus = 3
            end
        end
    end
end

do
    local f, o = fixture()
    o.position, o.now, o.skill = point(3100), 4, true
    local _, actions = f:step(o)
    assert(#actions == 0, "a native skill is still moving the actor")
    o.now, o.skill = 4.25, false
    local _, finished = f:step(o)
    assert(finished[#finished].name == "warp", "distance rescue resumes after the skill")
end

do
    local f, o = fixture()
    o.position = point(50, 0, 450)
    local _, actions = f:step(o)
    assert(actions[1].name == "installTree" and actions[1].argument == "passive")
    assert(actions[2].name == "moveToActor", "regroup before acquiring enemies on another floor")
end

do
    local f, o = fixture()
    f.catching = true
    o.position, o.moveStatus = point(1100), 3
    o.runSpeed, o.catchSpeed, o.originalSpeed, o.speed = 520, 760, 500, 760
    local state, actions = f:step(o)
    assert(state == "fighting" and #actions == 1)
    assert(actions[1].name == "setSpeed" and actions[1].argument == 520, "use normal speed for a combat approach")
end

-- Assist mode with a valid locked enemy roams proactively without EVE being in battle,
-- and changing follow distance tier resets stationary side-step state immediately.
do
    local f, o = fixture()
    o.eveBattle, o.battleMode, o.installed, o.hasEnemy = false, "assist", "assist", true
    o.position, o.now = point(550), 4
    local state, actions = f:step(o)
    assert(state == "fighting" and #actions == 0, "proactive assist lock must not be pulled back to EVE mid-approach")

    o.hasEnemy, o.battleMode, o.installed = false, "passive", "passive"
    o.position, o.eveVelocity, o.yaw = point(200), {X = 0, Y = 0}, 0
    f:step(o)
    o.now = 5.2
    local _, standActions = f:step(o)
    assert(#standActions == 1 and standActions[1].reason == "stand")
    f:applied(standActions[1], true, o.now)
    o.settings.follow = "far"
    o.now = 5.6
    local _, repositionActions = f:step(o)
    assert(#repositionActions == 1 and repositionActions[1].reason == "stand", "tier change triggers immediate reposition")

    -- Active combat expands the fighting arena to 28m and recovers from combat regroup in 1.2s without 6s penalty.
    local cf, co = fixture()
    co.eveBattle, co.inCombat, co.battleMode, co.installed = true, true, "native", "native"
    co.position, co.now = point(2200), 10
    local cState, cActions = cf:step(co)
    assert(cState == "fighting" and #cActions == 0 and not cf:isRegrouping(), "22m lunge stays in combat without regrouping")
    co.position, co.now = point(2900), 10.5
    cState, cActions = cf:step(co)
    assert(cActions[1].name == "installTree" and cActions[1].argument == "passive" and cActions[1].reason == "enterRegroup")
    cf:applied(cActions[1], true, co.now)
    co.installed = "passive"
    co.position, co.now = point(1150), 11.8
    cState, cActions = cf:step(co)
    assert(cActions[1].name == "installTree" and cActions[1].argument == "native", "combat regroup resumes in 1.2s at 11.5m")
    cf:applied(cActions[1], true, co.now)
    assert(not cf:isRegrouping())

    -- When no enemy is locked and EVE actively runs away (>= 350 cm/s), follow resumes at normal spacing instead of stranding to 26 m.
    local lf, lo = fixture()
    lo.eveBattle, lo.inCombat, lo.hasEnemy = true, false, false
    lo.eve, lo.position, lo.eveVelocity, lo.now = point(0), point(-600), point(600), 12
    expectMove(lf, lo, 220)
end
