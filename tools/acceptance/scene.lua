-- Development-only acceptance job. The CLI submits one action at a time via lab.
local Actor = require("sc_companion_actor")
local Json = require("sc_json")
local Roster = require("sc_roster")
local Override = require("sc_table_override")
local Registry = "__StellarCompanionsAcceptance"
local NAVIGATION = "/Script/NavigationSystem.Default__NavigationSystemV1"
local DATA = "/Game/Local/Data/"
local HOOK = "/Script/SB.SBCharacter:NotifyBP_ChangeCrowdControl"
local RULE_MOVEMENT = 5 -- ESBCharacterMoveType_LogicRule, corroborated by combat samples.
local MONSTER, BOSS_MONSTER = 3, 4 -- ESBActorType
local EXTENT = {X = 60, Y = 60, Z = 250}
local FIXTURES = {
    dummy = {characterRow = "M_DummyA", characterId = 40010, className = "CH_M_Dummy_01_Blueprint_C", classPath = "/Script/SB.SBCharacter"},
    cricket = {characterRow = "M_ClriketA", characterId = 50030, className = "CH_M_NA_03_BP_C", classPath = "/Script/SB.SBCharacter"},
}
local state = rawget(_G, Registry)

local function complete(data, passed, reason)
    data.passed, data.reason, data.perf = passed, reason, sc.perf:snapshot()
    value(data)
    done()
end

local function floorDistance(a, b)
    return math.sqrt((a.X - b.X)^2 + (a.Y - b.Y)^2)
end

local function vector(x, y, z)
    return {X = x, Y = y, Z = z}
end

local function name(value)
    if value == nil then return nil end
    return type(value) == "string" and value or kit.str(value)
end

local function rounded(value)
    return value and math.floor(value * 10 + 0.5) / 10 or nil
end

local function speed(actor)
    local velocity = Actor.velocity(actor)
    if velocity then
        return math.sqrt(velocity.X^2 + velocity.Y^2)
    end
end

local function direction(yaw)
    local angle = math.rad(yaw)
    return vector(math.cos(angle), math.sin(angle), 0)
end

local function offset(origin, yaw, distance)
    local heading = direction(yaw)
    return vector(origin.X + heading.X * distance, origin.Y + heading.Y * distance, origin.Z)
end

local function tableObject(key)
    return Override.data(_G, DATA .. key .. "." .. key)
end

local function row(object, key)
    local ok, result = pcall(Override.row, object, key)
    if ok then return result end
end

local function requireOrigin(s, playable)
    local current = sc.world:get()
    if not current or current.worldKey ~= s.worldKey or current.pawn ~= s.pawn
        or not Actor.valid(s.pawn) or sc.world.mapChanged then
        return nil, "The world or EVE changed during acceptance"
    end
    if playable and sc.world:state() ~= "playable" then
        return nil, "The game is no longer playable"
    end
    return current
end

local function project(s, position)
    local out = {}
    local projected = Actor.call(s.nav, "K2_ProjectPointToNavigation", s.pawn, position, out, nil, nil, EXTENT)
    if projected ~= true then return nil end
    local p = out.ProjectedLocation or out
    if type(p.X) == "number" and type(p.Y) == "number" and type(p.Z) == "number" then
        return vector(p.X, p.Y, p.Z)
    end
end

local function clearRay(s, a, b)
    -- A false NavigationRaycast return means no blocked nav edge along the full straight segment.
    -- This test uses SDK NavigationSystem.hpp, and still verifies target arrival through actor readback.
    local ok, hit = Actor.invoke(s.nav, "NavigationRaycast", s.pawn, a, b, {}, nil, s.controller)
    return ok and hit == false
end

local function routeFor(s, start)
    local base = project(s, start)
    if not base or floorDistance(base, start) > 60 or math.abs(base.Z - start.Z) > 180 then return end
    local height = start.Z - base.Z
    for _, delta in ipairs({0, 90, -90, 180, 45, -45, 135, -135}) do
        local yaw = s.rotation.Yaw + delta
        local first = offset(base, yaw, 1200)
        local a = project(s, first)
        if a and floorDistance(a, first) <= 60 and clearRay(s, base, a) and clearRay(s, a, base) then
            return {{position = vector(a.X, a.Y, a.Z + height), yaw = yaw},
                {position = start, yaw = yaw + 180}}, height
        end
    end
end

local function instance(s, id)
    local entry = sc.companions.entries[id]
    local actor = entry and entry.actor
    if not actor or not Actor.inWorld(actor, s) or Actor.hasForeignTag(actor)
        or Actor.taggedUid(actor) ~= entry.uid then return end
    return entry, actor
end

local function inScene(s, actor)
    if not Actor.inWorld(actor, s) or Actor.hidden(actor) then return false end
    local position = Actor.position(actor)
    return position ~= nil and Actor.distance2(position, s.origin) <= 50000^2
end

local function presence(s, id, entry, actor)
    local tracked = sc.companions.entries[id]
    local evidence = {
        owned = tracked == entry and tracked.actor == actor, valid = Actor.valid(actor),
        state = tracked and tracked.state, lastTeleport = tracked and tracked.lastTeleport,
    }
    if evidence.lastTeleport == -math.huge then evidence.lastTeleport = nil end
    if not evidence.valid then return evidence, "invalid native actor" end
    evidence.uid = Actor.taggedUid(actor)
    evidence.inWorld = Actor.inWorld(actor, s)
    evidence.hidden = Actor.hidden(actor)
    local pos = Actor.position(actor)
    if pos then evidence.originDistance = rounded(math.sqrt(Actor.distance2(pos, s.origin))) end
    if not evidence.owned then return evidence, "runtime ownership changed" end
    if evidence.uid ~= entry.uid then return evidence, "native ownership tag changed" end
    if not evidence.inWorld then return evidence, "native world readback differs" end
    if not pos then return evidence, "native position readback unavailable" end
    if evidence.originDistance > 50000 then return evidence, "outside the acceptance area" end
    if evidence.hidden then return evidence, "native actor is hidden" end
    return evidence, nil, pos
end

local function unhook(s, disposing)
    s.observing = nil
    if not s.hook then return true end
    -- Loop.dispose unhooks before calling its cleanup callbacks.
    if not disposing and not sc.loop:dropHook(s.hook) then return false end
    s.hook = nil
    return true
end

local function restoreEve(s)
    if not s.moved then return true end
    local current = requireOrigin(s, false)
    if not current then return false end
    -- Replace any unfinished scripted target before teleporting back. The neutral
    -- duration and the immediately reached target let the native scripted move end.
    local movement = Actor.call(s.pawn, "GetMovementComponent")
    local sent = Actor.invoke(s.pawn, "SetMoveToTargetLocation", s.origin, direction(s.rotation.Yaw),
        420, 30, nil, 0)
    Actor.invoke(movement, "StopMovementImmediately")
    local teleported = Actor.call(s.pawn, "K2_TeleportTo", s.origin, s.rotation) == true
    local actual, rotation = Actor.position(s.pawn), Actor.call(s.pawn, "K2_GetActorRotation")
    local yawError = rotation and math.abs((rotation.Yaw - s.rotation.Yaw + 180) % 360 - 180)
    s.moved = not (sent and teleported and actual and Actor.distance2(actual, s.origin) <= 50^2
        and yawError and yawError <= 5)
    return not s.moved
end

local function fixtureIdentity(object, fixture)
    if not Actor.matchesCharacter(object, fixture.def, fixture.stances) then return false end
    return not fixture.tribe or Actor.tribe(object) == fixture.tribe
end

local function closeFixtureWatch(fixture)
    if fixture.buffer then
        sc.companions.native:finishSpawn(fixture.def, fixture.buffer)
        fixture.buffer = nil
    end
end

local function claimFixture(s, fixture)
    if not fixture.buffer or fixture.buffer.overflow then return nil, "Missing or ambiguous fixture observations" end
    local found, foundAddress
    for _, object in ipairs(fixture.buffer) do
        local pos = inScene(s, object) and Actor.position(object)
        if pos and (not fixture.point or Actor.distance2(pos, fixture.point) <= 500^2)
            and fixtureIdentity(object, fixture) and not Actor.taggedUid(object) then
            local address = Actor.address(object)
            if foundAddress and address ~= foundAddress then return nil, "Multiple matching native fixtures near the request" end
            if address then found, foundAddress = object, address end
        end
    end
    return found
end

local function fixtureGone(s, fixture)
    local actor = fixture.actor
    if not actor then return false end
    if not Actor.valid(actor) or not Actor.inWorld(actor, s) or not fixtureIdentity(actor, fixture) then return true end
    local pos = Actor.position(actor)
    return pos and Actor.distance2(pos, s.origin) > 50000^2
end

local function cleanupFixtures(s, allowClaim)
    local current = requireOrigin(s, false)
    local clean, unresolved = true, Json.array()
    for key, fixture in pairs(s.fixtures) do
        if not fixture.actor and allowClaim and current then fixture.actor = claimFixture(s, fixture) end
        if fixture.actor then closeFixtureWatch(fixture) end
        if not fixture.actor or not current then
            unresolved[#unresolved + 1] = key
            clean = false
        elseif not fixtureGone(s, fixture) then
            Actor.stop(fixture.actor, "SC acceptance")
            if not Actor.destroy(fixture.actor) then
                unresolved[#unresolved + 1] = key
                clean = false
            end
        end
    end
    return clean, unresolved
end

local function releasedFixtures(s)
    local released = Json.array()
    for key, fixture in pairs(s.fixtures) do
        if fixtureGone(s, fixture) then
            released[#released + 1] = key
            s.fixtures[key] = nil
        end
    end
    return next(s.fixtures) == nil, released
end

local function clearState(s)
    for _, fixture in pairs(s.fixtures or {}) do closeFixtureWatch(fixture) end
    if s.cancelWatch then s.cancelWatch() end
    if rawget(_G, Registry) == s then rawset(_G, Registry, nil) end
end

local function emergency(s, disposing)
    unhook(s, disposing)
    cleanupFixtures(s, true)
    restoreEve(s)
    clearState(s)
end

local function copyMap(items)
    local result = {}
    for key, value in pairs(items) do result[key] = value end
    return result
end

local function prepare()
    assert(not state, "Another acceptance run owns the scene")
    local current = assert(sc.world:get(), "No active world")
    assert(sc.world:state() == "playable" and not sc.world.mapChanged, "World is not playable")
    local manager = assert(sc.companions, "Deploy the development runtime first")
    assert(not next(manager.active) and not next(manager.entries) and not next(manager.cleanup)
        and not manager.job and not manager.spawn and not manager.interruptedSpawn and not manager.dirty,
        "Dismiss the existing squad and wait for outstanding operations before acceptance")
    local pawn = current.pawn
    local movement = Actor.call(pawn, "GetMovementComponent")
    assert(Actor.call(movement, "IsMovingOnGround") == true and (speed(pawn) or math.huge) <= 30,
        "EVE must be stationary on standable ground")
    local battle = Actor.get(pawn, "bBattleState")
    assert(battle == false or battle == 0, "EVE must be outside battle before acceptance")
    local position = assert(Actor.position(pawn), "Could not read EVE's original position")
    local rot = assert(Actor.call(pawn, "K2_GetActorRotation"), "Could not read EVE's original orientation")
    local prepared = {
        token = args.token, pawn = pawn, controller = current.controller, worldKey = current.worldKey,
        origin = position, rotation = {Pitch = rot.Pitch, Yaw = rot.Yaw, Roll = rot.Roll},
        nav = assert(kit.find(NAVIGATION), "The navigation system is unavailable"),
        fixtures = {}, instances = {}, expires = os.clock() + 180,
        savedStances = copyMap(manager.stances), savedForms = copyMap(manager.forms),
    }
    prepared.route, prepared.groundHeight = routeFor(prepared, position)
    assert(prepared.route, "No clear 12m out-and-back navigation route")
    local hudCount = 0
    local foundHud, candidates = pcall(FindAllOf, "WB_MainHUD_Master_C")
    for _, candidate in ipairs(foundHud and candidates or {}) do
        if Actor.call(candidate, "IsInViewport") == true
            and Actor.call(candidate, "GetOwningPlayer") == current.controller then
            local widget = Actor.get(candidate, "WB_MainHUD_EnemyInfo")
            if Actor.valid(widget) then
                hudCount = hudCount + 1
                prepared.hud, prepared.hudMaster = widget, candidate
            end
        end
    end
    if hudCount ~= 1 then prepared.hud, prepared.hudMaster = nil, nil end
    rawset(_G, Registry, prepared)
    local token = prepared.token
    sc.loop:ownCleanup(function()
        local active = rawget(_G, Registry)
        if active and active.token == token then emergency(active, true) end
    end)
    -- Failsafe when the CLI dies or loses the development mailbox. It does no
    -- scans, writes or UObject reflection until the single expiration.
    prepared.cancelWatch = sc.loop:frame(function(now)
        if now < prepared.expires then return end
        emergency(prepared, false)
        return true
    end, {name = "acceptance-watch"})
    complete({worldKey = prepared.worldKey, map = current.map, origin = position, route = prepared.route}, true)
end

local function bossOverlay(s)
    local panel = Actor.get(s.hud, "Overlay_BossInfo")
    local visible = Actor.call(panel, "IsVisible")
    if type(visible) ~= "boolean" then return nil end
    for _, widget in ipairs({s.hud, s.hudMaster}) do
        local ancestor = Actor.call(widget, "IsVisible")
        if type(ancestor) ~= "boolean" then return nil end
        visible = visible and ancestor
    end
    return visible
end

local function inspect(s)
    local entry, actor = instance(s, args.id)
    assert(actor and entry.uid == args.uid, "No owned live companion matches the summon")
    s.instances[args.id] = {actor = actor, entry = entry}
    local ctrl = Actor.call(actor, "GetController")
    local brain = Actor.get(actor, "BrainComponent")
    local ctrlBrain = Actor.get(ctrl, "BrainComponent")
    local brainAddress = Actor.address(brain)
    local stance = name(Actor.call(actor, "GetCurrentStanceName"))
    local source = assert(row(tableObject("CharacterTable"), entry.def.characterRow), "Original character row missing")
    local data = {
        uid = entry.uid, form = entry.def.form, actor = kit.full(actor), controller = kit.full(ctrl),
        tree = entry.installed, treeRunning = Actor.call(brain, "IsRunning") == true,
        sameBrain = brainAddress ~= nil and brainAddress == Actor.address(ctrlBrain),
        tribe = name(Actor.get(actor, "Tribe")), expectedTribe = args.tribe,
        expectedActorType = entry.expectedActorType, tableActorType = source.ActorType,
        tableTribe = name(source.Tribe), stance = stance,
    }
    if entry.def.boss then data.bossOverlayVisible = bossOverlay(s) end
    local expectedType = data.tableActorType == BOSS_MONSTER and MONSTER or data.tableActorType
    local pass = data.form == args.form and data.tribe == args.tribe and data.sameBrain and data.treeRunning
        and data.tree == "passive" and data.expectedActorType ~= nil and data.expectedActorType == expectedType
    complete(data, pass, not pass and "Form, faction, spawn-row ActorType or running tree readback mismatch" or nil)
end

local function squad(s)
    local members = {}
    for _, id in ipairs(Roster.order) do
        local entry, actor = instance(s, id)
        assert(actor and entry.installed == "passive", id .. " is unavailable or its passive tree is inactive")
        assert(s.instances[id] and s.instances[id].entry == entry and s.instances[id].actor == actor,
            id .. " no longer matches the inspected companion")
        members[#members + 1] = {id = id, entry = entry, actor = actor}
    end
    return members
end

local function moveEve(s, leg)
    s.moved = true
    local origin = assert(Actor.position(s.pawn), "EVE position unavailable")
    local yaw = math.deg(math.atan(leg.position.Y - origin.Y, leg.position.X - origin.X))
    assert(Actor.invoke(s.pawn, "SetMoveToTargetLocation", leg.position, direction(yaw), 500, 30, nil, 0),
        "EVE SetMoveToTargetLocation failed")
end

local function relocateEve(s, point)
    s.moved = true
    local teleported = Actor.call(s.pawn, "K2_TeleportTo", point, s.rotation) == true
    local actual = Actor.position(s.pawn)
    return teleported and actual and Actor.distance2(actual, point) <= 50^2
end

local function cameraAngle(eve, position, yaw)
    local dx, dy = position.X - eve.X, position.Y - eve.Y
    if dx * dx + dy * dy <= 1 then return nil end
    return (math.deg(math.atan(dy, dx)) - yaw + 180) % 360 - 180
end

local function follow(s)
    local members = squad(s)
    local route = s.route
    local previousEve = assert(Actor.position(s.pawn), "EVE position unavailable")
    assert(floorDistance(previousEve, s.origin) <= 50, "EVE moved from the planned start")
    local data = {companions = {}, route = route}
    local leg, moving, stageStart, previousTime = 1, true, 0, 0
    local eveStarted, stationaryEve, issue
    for _, member in ipairs(members) do
        assert(type(member.entry.moveRequests) == "number", "Movement request count unavailable")
        member.beforeMove, member.beforeWarp = member.entry.moveRequests, member.entry.lastTeleport
        local position = assert(Actor.position(member.actor), member.id .. " position unavailable")
        member.record = {maxDistance = rounded(floorDistance(previousEve, position)), stops = Json.array(),
            startDelaysMs = Json.array({Json.null, Json.null})}
        data.companions[member.id] = member.record
    end

    local function finish(ok, reason)
        for _, member in ipairs(members) do
            local record, entry = member.record, member.entry
            record.requests = entry.moveRequests - member.beforeMove
            record.teleported = entry.lastTeleport ~= member.beforeWarp
            if ok and (record.teleported or record.requests <= 0) then
                ok, reason = false, member.id .. " teleported or had no movement requests"
            end
        end
        complete(data, ok, reason)
    end

    moveEve(s, route[leg])
    keep(26000)
    every(100, function(elapsed)
        local current, reason = requireOrigin(s, true)
        if not current then finish(false, reason); return true end
        local eve = Actor.position(s.pawn)
        if not eve then finish(false, "EVE location readback unavailable"); return true end
        -- Scripted EVE movement can report zero native velocity. Measure displacement
        -- between samples so the route and stationary segments use the same signal.
        local eveSpeed = floorDistance(eve, previousEve) * 1000 / math.max(1, elapsed - previousTime)
        previousEve, previousTime = eve, elapsed
        if moving and not eveStarted and eveSpeed > 40 then eveStarted = elapsed end
        local stopping = not moving and elapsed - stageStart >= 4000
        local yaw = stopping and Actor.controlYaw(current.controller)
        if stopping and yaw == nil then finish(false, "Camera yaw readback unavailable"); return true end
        for _, member in ipairs(members) do
            local record = member.record
            local evidence, absent, position = presence(s, member.id, member.entry, member.actor)
            if absent then
                record.presence = evidence
                finish(false, member.id .. " " .. absent)
                return true
            end
            local npcSpeed = speed(member.actor)
            if not npcSpeed then finish(false, member.id .. " horizontal velocity readback unavailable"); return true end
            local gap = floorDistance(eve, position)
            record.maxDistance = math.max(record.maxDistance, rounded(gap))
            if moving and eveStarted and npcSpeed > 40 and record.startDelaysMs[leg] == Json.null then
                record.startDelaysMs[leg] = rounded(elapsed - eveStarted)
            end
            if stopping then
                local angle = cameraAngle(eve, position, yaw)
                record.stops[leg] = {distance = rounded(gap),
                    cameraAngle = rounded(angle), speed = rounded(npcSpeed)}
                if record.startDelaysMs[leg] == Json.null or npcSpeed > 40 or not angle then
                    issue = issue or member.id .. " did not start and stop with a measurable camera angle"
                end
            end
        end
        if moving then
            local target = route[leg].position
            if floorDistance(eve, target) <= 45 and math.abs(eve.Z - target.Z) <= 120 and eveSpeed <= 40 then
                moving, stageStart, stationaryEve = false, elapsed, eve
            elseif elapsed - stageStart > 8000 then
                finish(false, "EVE did not reach and stop on leg " .. leg)
                return true
            end
        elseif floorDistance(stationaryEve, eve) > 45 or eveSpeed > 40 then
            finish(false, "EVE moved during the four-second stationary segment")
            return true
        elseif stopping then
            if leg == #route then
                finish(issue == nil, issue)
                return true
            end
            leg, moving, stageStart, eveStarted = leg + 1, true, elapsed, nil
            moveEve(s, route[leg])
        end
    end)
end

local function projectedEveDestination(s, eve, center, radius, accepts)
    local ground = project(s, eve)
    if not ground then return end
    for _, delta in ipairs({0, 90, -90, 180, 45, -45, 135, -135}) do
        local probe = offset(center, s.route[1].yaw + delta, radius)
        local target = project(s, probe)
        if target and floorDistance(probe, target) <= 60 and clearRay(s, ground, target) and accepts(target) then
            return vector(target.X, target.Y, target.Z + s.groundHeight)
        end
    end
end

local function readSpeed(s)
    local members = squad(s)
    local eve = assert(Actor.position(s.pawn), "EVE location unavailable")
    local data = {companions = {}}
    local issue
    for _, member in ipairs(members) do
        local entry = member.entry
        local normal, catchup = entry.def.runSpeed, entry.def.catchSpeed
        local observed = Actor.runSpeed(member.actor)
        member.record = {originalSpeed = entry.originalRunSpeed, expectedNormal = normal,
            expectedCatchup = catchup, initialSpeed = observed}
        data.companions[member.id] = member.record
        member.position = Actor.position(member.actor)
        member.beforeWarp = entry.lastTeleport
        if type(normal) ~= "number" or type(catchup) ~= "number" or type(entry.originalRunSpeed) ~= "number" then
            issue = issue or member.id .. " speed configuration or claim readback missing"
        elseif observed ~= normal then
            issue = issue or member.id .. " did not have the expected normal speed before the catch-up check"
        elseif not member.position then
            issue = issue or member.id .. " position unavailable"
        end
    end
    if issue then complete(data, false, issue); return end
    local target = projectedEveDestination(s, eve, eve, 1550, function(point)
        for _, member in ipairs(members) do
            local gap = floorDistance(point, member.position)
            if gap <= 950 or gap >= 2400 then return false end
        end
        return true
    end)
    if not target or not relocateEve(s, target) then
        complete(data, false, "No reachable catch-up test position 9.5 to 24 m from all companions")
        return
    end
    data.eveTarget = target
    keep(12000)
    every(100, function(elapsed)
        local current, reason = requireOrigin(s, true)
        if not current then complete(data, false, reason); return true end
        local observedAll = true
        for _, member in ipairs(members) do
            local record = member.record
            local evidence, absent = presence(s, member.id, member.entry, member.actor)
            if absent or member.entry.lastTeleport ~= member.beforeWarp then
                record.presence = evidence
                complete(data, false, member.id .. " " .. (absent or "teleported during the catch-up check"))
                return true
            end
            local observed = Actor.runSpeed(member.actor)
            if observed == record.expectedCatchup then
                record.catchupSpeed = observed
            elseif record.catchupSpeed and observed == record.expectedNormal then
                record.returnedSpeed = observed
            end
            if not record.returnedSpeed then observedAll = false end
        end
        if observedAll or elapsed >= 8500 then
            complete(data, observedAll, not observedAll and "Missing catch-up or restored normal speed readback" or nil)
            return true
        end
    end)
end

local function fixturePoint(s, near, yaw, radius, clearance, pointToAvoid)
    local ground = project(s, near)
    if not ground then return nil end
    local current = Actor.position(s.pawn)
    if not current then return nil end
    for _, delta in ipairs({0, 45, -45, 90, -90, 180}) do
        local requested = offset(ground, yaw + delta, radius)
        local target = project(s, requested)
        if target and floorDistance(target, requested) <= 60 and clearRay(s, ground, target)
            and floorDistance(target, current) >= clearance
            and (not pointToAvoid or floorDistance(target, pointToAvoid) >= 260) then
            return vector(target.X, target.Y, target.Z + s.groundHeight)
        end
    end
end

local function spawnFixture(s, key, point, current, onReady, onFail)
    local def = FIXTURES[key]
    local rowObject = assert(row(tableObject("CharacterTable"), def.characterRow), "Fixture character row missing")
    assert(rowObject.ID == def.characterId, "Fixture ID differs from the requested character")
    local stances, hasStances = {}, false
    local default = name(rowObject.DefaultStanceAlias)
    if default and default ~= "None" then stances[default], hasStances = true, true end
    if kit.arr then
        for _, alias in ipairs(kit.arr(rowObject.StanceAliasArray) or {}) do
            local label = name(alias)
            if label and label ~= "None" then stances[label], hasStances = true, true end
        end
    end
    local native = sc.companions.native
    local fixture = {def = def, point = point, stances = hasStances and stances or nil,
        tribe = name(rowObject.Tribe), buffer = native:watchSpawn(def, point)}
    if not fixture.buffer then onFail("Cannot observe a native " .. key .. " request"); return end
    s.fixtures[key] = fixture
    local yaw = math.deg(math.atan(s.origin.Y - point.Y, s.origin.X - point.X))
    if not native:request(def, current, point, {Pitch = 0, Yaw = yaw, Roll = 0}) then
        closeFixtureWatch(fixture)
        onFail("Native spawn request for " .. key .. " did not confirm")
        return
    end
    local function search(final)
        if not requireOrigin(s, true) then onFail("World changed while claiming " .. key); return end
        local actor, ambiguous = claimFixture(s, fixture)
        if actor then
            fixture.actor = actor
            native:rememberSpawn(fixture.buffer, actor)
            closeFixtureWatch(fixture)
            onReady(actor)
        elseif ambiguous or final then
            onFail(ambiguous or ("No unique, nearby native fixture for " .. key .. " after the spawn request"))
        else
            after(1100, function() search(true) end)
        end
    end
    after(400, function() search(false) end)
end

local function combat(s)
    local entry, actor = instance(s, args.id)
    local current = assert(requireOrigin(s, true))
    assert(entry and actor, "The companion is missing")
    assert(args.attackable and entry.installed == "passive" or not args.attackable
        and entry.installed == "assist" and #entry.skills > 0, "The required native combat tree is not active")
    assert(next(s.fixtures) == nil, "A previous fixture is still present")
    assert(not s.hook, "A previous hit hook is still registered")
    local start, eve = assert(Actor.position(actor)), assert(Actor.position(s.pawn))
    local away = math.deg(math.atan(start.Y - eve.Y, start.X - eve.X))
    local point = assert(fixturePoint(s, start, away, 700, 270), "No accessible ground for the training dummy")
    local data = {samples = Json.array(), eveCrowdControl = 0, companionCrowdControl = 0, dummyCrowdControl = 0,
        approached = false, attacked = false, monsterAttacked = false, dummyRemoved = false}
    local dummy, monster, dummyAddress
    local eveAddress = assert(Actor.address(s.pawn), "Player identity unavailable")
    local companionAddress = assert(Actor.address(actor), "Companion identity unavailable")
    local pre, post = RegisterHook(HOOK, function(context, control)
        if not s.observing then return end
        local object, kind = context:get(), control:get()
        if type(kind) ~= "number" or kind < 1 or kind > 4 then return end
        local address = Actor.address(object)
        if address == eveAddress then
            data.eveCrowdControl = data.eveCrowdControl + 1
        elseif address == companionAddress then
            data.companionCrowdControl = data.companionCrowdControl + 1
        elseif address and address == dummyAddress then
            data.dummyCrowdControl = data.dummyCrowdControl + 1
        end
    end)
    assert(type(pre) == "number" and type(post) == "number", "CrowdControl hook did not register")
    s.hook = sc.loop:trackHook(HOOK, pre, post)
    s.observing = true
    local function finish(ok, reason)
        if not unhook(s, false) then
            ok, reason = false, (reason and reason .. "; " or "") .. "Could not remove the hit observer"
        end
        complete(data, ok, reason)
    end

    local function guarded(fn)
        return function(...)
            local ok, reason = pcall(fn, ...)
            if not ok then finish(false, tostring(reason)) end
        end
    end

    local function attackReader(unit)
        local previousSkill, previousMove = Actor.runningSkill(unit), Actor.lastMoveType(unit)
        return function()
            local skill, move = Actor.runningSkill(unit), Actor.lastMoveType(unit)
            local started = skill == true and previousSkill == false
            if skill == nil then
                started = previousMove ~= nil and previousMove ~= RULE_MOVEMENT and move == RULE_MOVEMENT
            end
            previousSkill, previousMove = skill, move
            return started, skill, move
        end
    end

    local function observe()
        local readCompanion = attackReader(actor)
        local readMonster = monster and attackReader(monster)
        local startTime = os.clock()
        local initialRange = floorDistance(assert(Actor.position(actor)), assert(Actor.position(dummy)))
        data.initialDummyDistance = rounded(initialRange)
        data.minDummyDistance = rounded(initialRange)
        local absentSince, dummyAbsentSince
        every(100, guarded(function(elapsed)
            local ready, reason = requireOrigin(s, true)
            if not ready then finish(false, reason); return end
            local attacked, skill, moveType = readCompanion()
            local monsterAttack, monsterSkill, monsterMove
            if readMonster then monsterAttack, monsterSkill, monsterMove = readMonster() end
            local location = Actor.position(actor)
            if not location or not Actor.inWorld(actor, s) or Actor.distance2(location, s.origin) > 50000^2
                or Actor.hasForeignTag(actor) or Actor.taggedUid(actor) ~= entry.uid then
                finish(false, "Companion left the scene during combat")
                return
            end
            if Actor.hidden(actor) and skill ~= true then
                absentSince = absentSince or elapsed
                if elapsed - absentSince > 1500 then finish(false, "Companion stayed hidden after its skill"); return end
            else
                absentSince = nil
            end
            local dummyPosition = Actor.position(dummy)
            local inWorld = Actor.valid(dummy) and Actor.inWorld(dummy, s)
            if inWorld and not dummyPosition then finish(false, "Dummy location unavailable"); return end
            local alive = inWorld and Actor.distance2(dummyPosition, s.origin) <= 50000^2
            if alive and not fixtureIdentity(dummy, s.fixtures.dummy) then
                finish(false, "Dummy ownership changed before removal could be confirmed")
                return
            end
            if alive then dummyAbsentSince = nil else dummyAbsentSince = dummyAbsentSince or elapsed end
            data.dummyRemoved = dummyAbsentSince ~= nil and elapsed - dummyAbsentSince >= 500
            if attacked then data.attacked = true end
            if monsterAttack then data.monsterAttacked = true end
            local dummyLoc = alive and not Actor.hidden(dummy) and dummyPosition
            local gap = location and dummyLoc and floorDistance(location, dummyLoc)
            if gap then
                data.minDummyDistance = math.min(data.minDummyDistance, rounded(gap))
                if gap <= 320 or initialRange - gap >= 150 then data.approached = true end
            end
            data.samples[#data.samples + 1] = {ms = rounded(elapsed), dummyDistance = rounded(gap),
                eveDummyDistance = dummyLoc and rounded(floorDistance(assert(Actor.position(s.pawn)), dummyLoc)),
                moveType = moveType, monsterMoveType = monsterMove, runningSkill = skill, monsterRunningSkill = monsterSkill,
                hidden = Actor.hidden(actor), dummyInScene = alive}
            if data.eveCrowdControl > 0 and not args.attackable then
                finish(false, "EVE received a CrowdControl event during the dummy check")
                return
            end
            local observedAttack = data.companionCrowdControl > 0 and data.monsterAttacked
            if args.attackable and (observedAttack or os.clock() - startTime >= 16) then
                finish(observedAttack, not observedAttack
                    and "Missing the Cricket attack signal or a CrowdControl event on Tachy" or nil)
            elseif not args.attackable and (data.dummyRemoved or os.clock() - startTime >= 18) then
                local ok = data.approached and data.attacked and data.dummyRemoved
                finish(ok, not ok and "Missing approach, a fresh attack signal or confirmed training-dummy removal" or nil)
            end
        end))
    end

    keep(30000)
    guarded(function()
        -- A hostile test actor may move EVE without any scripted route input.
        s.moved = true
        spawnFixture(s, "dummy", point, current, guarded(function(object)
            dummy = object
            dummyAddress = assert(Actor.address(dummy), "Dummy identity unavailable")
            data.dummy = kit.full(dummy)
            if not args.attackable then observe(); return end
            local beside = assert(fixturePoint(s, assert(Actor.position(dummy)), away + 90, 290, 430, point),
                "No accessible ground for the Cricket beside the dummy")
            spawnFixture(s, "cricket", beside, current, guarded(function(cricket)
                monster = cricket
                data.monster = kit.full(cricket)
                observe()
            end), function(reason) finish(false, reason) end)
        end), function(reason) finish(false, reason) end)
    end)()
end

if args.action == "prepare" then
    prepare()
    return
end

assert(state and state.token == args.token and state.worldKey == args.world, "Acceptance scene token mismatch")
state.expires = os.clock() + 180
local current, why = requireOrigin(state, args.action ~= "finish" and args.action ~= "clean_fixtures")
if not current then
    complete({}, false, why)
    return
end

if args.action == "guard" then
    local owned = true
    if args.id then
        local entry, actor = instance(state, args.id)
        local tracked = sc.companions.entries[args.id]
        if actor and entry.uid == args.uid then state.instances[args.id] = {actor = actor, entry = entry} end
        owned = tracked and tracked.uid == args.uid
            or not tracked and not sc.companions.active[args.id]
    end
    complete({}, owned, not owned and "The companion was replaced by another request" or nil)
elseif args.action == "inspect" then
    inspect(state)
elseif args.action == "speed" then
    readSpeed(state)
elseif args.action == "follow" then
    follow(state)
elseif args.action == "combat" then
    combat(state)
elseif args.action == "clean_fixtures" or args.action == "reset" then
    local unhooked = unhook(state, false)
    local cleaned, unresolved = cleanupFixtures(state, true)
    local restored = args.action ~= "reset" or restoreEve(state)
    -- A native destroy call may return before the pool moves the object.
    local removed = Json.array()
    keep(3000)
    every(100, function(elapsed)
        local gone, released = releasedFixtures(state)
        for _, key in ipairs(released) do removed[#removed + 1] = key end
        if gone or elapsed >= 1500 then
            local ok = unhooked and cleaned and gone and restored
            complete({released = removed, unresolved = unresolved, eveRestored = restored}, ok,
                not ok and "Some native fixtures, hooks or EVE's position were not restored" or nil)
        end
    end)
elseif args.action == "dismissed" then
    local prior = state.instances[args.id]
    local actor = prior and prior.actor
    local gone = not sc.companions.entries[args.id] and not sc.companions.active[args.id]
        and (not actor or not inScene(state, actor))
    local originalSpeed, runSpeed, speedReadback, speedRestored
    if args.verifySpeed then
        originalSpeed = prior and prior.entry.originalRunSpeed
        if gone and type(originalSpeed) == "number" then
            runSpeed = Actor.runSpeed(actor)
            if runSpeed ~= nil then
                speedReadback = "departed_actor"
            elseif not prior.entry.speedTouched and prior.entry.runSpeed == originalSpeed then
                -- The returned actor may be invalid. Use the adapter's verified
                -- readback from the write before destruction in that case.
                runSpeed, speedReadback = prior.entry.runSpeed, "before_pool_return"
            end
        end
        speedRestored = runSpeed ~= nil and runSpeed == originalSpeed
    end
    if gone then state.instances[args.id] = nil end
    local ok = gone and speedRestored ~= false
    complete({instanceGone = gone, speedRestored = speedRestored,
        originalSpeed = originalSpeed, runSpeed = runSpeed, speedReadback = speedReadback}, ok,
        not ok and "Companion departure or run speed restoration did not read back" or nil)
elseif args.action == "finish" then
    local manager = sc.companions
    local clean = not next(manager.active) and not next(manager.entries) and not next(manager.cleanup)
        and not manager.job and not manager.spawn and not manager.interruptedSpawn
    if clean then
        -- The acceptance CLI restores the exact original squad file after
        -- this job. Restore these in-memory preferences only on a clean squad.
        manager.stances, manager.forms = state.savedStances, state.savedForms
        manager.dirty = nil
    end
    local unhooked = unhook(state, false)
    local cleaned, unresolved = cleanupFixtures(state, true)
    local eveRestored = restoreEve(state)
    keep(3000)
    after(300, function()
        local gone, released = releasedFixtures(state)
        local position = Actor.position(state.pawn)
        eveRestored = eveRestored and position and Actor.distance2(position, state.origin) <= 50^2
        local ok = unhooked and clean and cleaned and gone and eveRestored
        if unhooked and cleaned and gone and eveRestored then clearState(state) end
        complete({eveRestored = eveRestored, evePosition = position, released = released,
            unresolved = unresolved, squadEmpty = clean},
            ok, not ok and "Some acceptance state could not be restored" or nil)
    end)
else
    error("Unknown acceptance action " .. tostring(args.action))
end
