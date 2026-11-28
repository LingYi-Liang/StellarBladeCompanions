package.path = "runtime/Scripts/?.lua;" .. package.path
local Config = require("sc_config")
local Json = require("sc_json")
local Roster = require("sc_roster")

local fixtureOwner
package.loaded.sc_tree = {install = function(actor, def, mode, uid, skills)
    assert(actor.valid and actor.id == def.id and #skills == 1)
    local f = fixtureOwner
    f.installs[#f.installs + 1] = {actor = actor, mode = mode, uid = uid}
    f.events[#f.events + 1] = "install:" .. mode
    return true
end}
package.loaded.sc_skills = {new = function()
    return {prepare = function(_, def) return {def.skills[1]} end}
end}
package.loaded.sc_spawn_tribe = {tribes = {npc = "NPC", drone = "Drone"}, new = function()
    return {begin = function() return true end, restore = function() return true end,
        hasPending = function() return false end}
end}
local Companions = require("sc_companions")

local function point(x, y, z) return {X = x, Y = y or 0, Z = z or 0} end
local function facing(yaw) return {Yaw = yaw or 0, Pitch = 0, Roll = 0} end
local function fname(text) return {ToString = function() return text end} end
local function tags()
    local values = {}
    return setmetatable({}, {
        __len = function() return #values end,
        __index = values,
        __newindex = function(_, slot, value)
            assert(type(value) == "table" and type(value.ToString) == "function", "Tags entries require FName wrappers")
            values[slot] = value
        end,
    })
end

local function fixture(options)
    options = options or {}
    local f = {time = 0, requests = {}, events = {}, installs = {}, scans = {}, actors = {}, writes = {},
        registrations = {}, drops = {}, content = options.content, invalidAccesses = 0, reflections = 0,
        camera = point(-600), notifications = {}}
    fixtureOwner = f
    local addresses = 100
    local function object(fields)
        addresses = addresses + 1
        local address = addresses
        fields.valid = true
        fields.IsValid = function(self) return self.valid end
        fields.GetAddress = function(self) assert(self.valid); return address end
        return fields
    end
    local function event(text) f.events[#f.events + 1] = text end
    function f.actor(id, location, ctx)
        local function read(self, value)
            f.reflections = f.reflections + 1
            if not self.valid then f.invalidAccesses = f.invalidAccesses + 1; error("read of invalid actor") end
            return self[value]
        end
        local actor = object({id = id, location = location, velocity = point(100), moveType = 0, skill = false,
            Tags = tags(), Tribe = fname("NPC"), bHidden = false, collision = true, teleports = {},
            CharacterMovement = object({MaxRunSpeedOverride = 150}),
            BrainComponent = object({StopLogic = function(_, reason) event("stop:" .. reason) end}),
            GetWorld = function(self) return read(self, "world") end,
            K2_GetActorLocation = function(self) return read(self, "location") end,
            GetVelocity = function(self) return read(self, "velocity") end,
            GetLastMoveType = function(self) return read(self, "moveType") end,
            IsRunningSkill = function(self) return read(self, "skill") end,
            SetActorHiddenInGame = function(self, value) event("hidden:" .. tostring(value)); self.bHidden = value end,
            GetActorEnableCollision = function(self) return self.collision end,
            SetActorEnableCollision = function(self, value, fast) assert(fast == false); event("collision:" .. tostring(value)); self.collision = value end,
            K2_TeleportTo = function(self, dest, rot)
                event("teleport:" .. id)
                self.teleports[#self.teleports + 1] = {destination = dest, rotation = rot, at = f.time}
                self.location = point(dest.X + (f.teleportOffset or 0), dest.Y, dest.Z)
                return true
            end,
            K2_DestroyActor = function(self) event("destroy:" .. id); self.valid = false end,
            world = ctx.world,
        })
        local controller = object({
            GetMoveStatus = function(self) return self.moveStatus end, moveStatus = 0,
            MoveToActor = function(self, goal, radius)
                assert(goal == f.ctx.pawn)
                self.moveStatus = 3
                actor.lastRadius = radius
                return 2
            end,
            StopMovement = function(self) event("stopMove:" .. id); self.moveStatus = 0 end,
        })
        actor.controller = controller
        actor.GetController = function(self) return read(self, "controller") end
        f.actors[id] = f.actors[id] or {}
        f.actors[id][#f.actors[id] + 1] = actor
        return actor
    end
    function f.scene()
        local scene = {world = object({})}
        scene.worldKey = tostring(scene.world:GetAddress())
        scene.pawn = object({location = point(0), skill = false,
            CharacterMovement = object({MovementMode = 1}),
            K2_GetActorLocation = function(self) return self.location end,
            K2_GetActorRotation = function() return facing() end,
            GetVelocity = function() return point(0) end,
            IsRunningSkill = function(self) return self.skill end,
            GetMovementComponent = function()
                return object({IsMovingOnGround = function() return not f.airborne end})
            end,
        })
        scene.controller = object({PlayerState = object({PlayerId = 91}),
            GetControlRotation = function()
                f.yawReads = (f.yawReads or 0) + 1
                return facing(f.cameraYaw)
            end, PlayerCameraManager = object({
            GetCameraLocation = function() return f.camera end,
            GetCameraRotation = function() return facing(f.cameraYaw) end,
        }), ServerRequest_CreateActor = function(_, characterId, location, rotation, player, cheat, playerId, event, index, spawnName)
            assert(spawnName:ToString() == "None")
            for _, id in ipairs(Roster.order) do
                if Roster[id].characterId == characterId then
                    if f.suppressSpawn then
                        f.requests[#f.requests + 1] = {id = id, at = f.time, location = location}
                        return
                    end
                    local actor = f.actor(id, location, scene)
                    f.requests[#f.requests + 1] = {id = id, actor = actor, at = f.time, location = location}
                    if f.notifications[Roster[id].classPath] then f.notifications[Roster[id].classPath](actor) end
                    return
                end
            end
            error("unknown character")
        end})
        return scene
    end
    f.ctx = f.scene()
    local navigation = object({K2_ProjectPointToNavigation = function(_, pawn, probe, result, data, filter, extent)
        assert(pawn == f.ctx.pawn and data == nil and filter == nil)
        assert((extent.X == 150 and extent.Y == 150 and extent.Z == 120) or (extent.X == 80 and extent.Z == 120)
            or (extent.X == 50 and extent.Z == 200))
        if f.blockCamera and extent.Z ~= 200 and probe.X < f.camera.X then return false end
        -- A flat floor at Z = 0 (EVE's capsule centre sits 90 cm above it).
        result.ProjectedLocation = point(probe.X, probe.Y, extent.X == 150 and (f.slotZ or 0) or 0)
        return true
    end,
    NavigationRaycast = function(_, pawn)
        assert(pawn == f.ctx.pawn)
        f.sideRays = (f.sideRays or 0) + 1
        return f.blockStation == true
    end,
    FindPathToLocationSynchronously = function(_, pawn, from, to)
        local length = math.sqrt((from.X - to.X)^2 + (from.Y - to.Y)^2)
        return object({IsPartial = function() return false end, GetPathLength = function() return length end})
    end})
    local classes = {}
    for _, id in ipairs(Roster.order) do classes[Roster[id].classPath] = object({}) end
    local env = {
        FName = fname,
        NotifyOnNewObject = function(path, callback)
            assert(not f.notifications[path], "a form is watched once across reload")
            f.notifications[path] = callback
        end,
        FindAllOf = function(short)
            f.scans[short] = (f.scans[short] or 0) + 1
            for _, id in ipairs(Roster.order) do
                if Roster[id].className == short then return f.actors[id] or {} end
            end
            error("unexpected class scan: " .. short)
        end,
        StaticFindObject = function(path)
            if path == "/Script/NavigationSystem.Default__NavigationSystemV1" then return navigation end
            return classes[path]
        end,
        RegisterHook = function(path, callback)
            assert(path == "/Script/SB.SBCharacter:Event_ChangeBattleState")
            if options.noHook then error("unavailable") end
            f.registrations[#f.registrations + 1] = callback
            return 110, 111
        end,
    }
    local loop = {
        trackHook = function(_, path, pre, post)
            assert(path == "/Script/SB.SBCharacter:Event_ChangeBattleState" and pre == 110 and post == 111)
            return {path = path, pre = pre, post = post}
        end,
        dropHook = function(_, hook) f.drops[#f.drops + 1] = hook; return true end,
    }
    local fs = {
        read = function(path) assert(path == "Runtime/squad.json"); return f.content end,
        writeAtomic = function(path, value)
            assert(path == "Runtime/squad.json")
            f.writes[#f.writes + 1], f.content = assert(Json.decode(value)), value
            return true
        end,
    }
    f.config = options.config or Config.defaults()
    function f.newManager(session, handoff)
        local manager = Companions.new({root = "Runtime", session = session, config = f.config, log = {
            write = function() end,
        }, loop = loop, env = env, fs = fs, clock = function() return f.time end, handoff = handoff})
        f.manager = manager
        return manager
    end
    local function writeSlot() return true end
    function f.pump(at, state)
        assert(at >= f.time)
        f.time = at
        f.manager:pump(f.ctx, state or "playable", writeSlot)
    end
    function f.spawn(id)
        local poll = assert(f.manager:command("summon", {id = id}))
        f.pump(f.time)
        f.pump(f.time + 0.5)
        local ok, code = poll()
        assert(ok and code == "ok", tostring(code))
        return f.requests[#f.requests].actor
    end
    function f.hold(id)
        local poll = assert(f.manager:command("hold", {id = id}))
        assert(poll() == nil, "hold waits for the game-thread pump")
        f.pump(f.time)
        return poll()
    end
    function f.status(id)
        for _, item in ipairs(assert(f.manager:status(), "expected state change")) do
            if item.id == id then return item end
        end
        error("status missing " .. id)
    end
    function f.battle(actor, inBattle)
        local callback = assert(f.registrations[#f.registrations])
        local get = function(value) return {get = function() return value end} end
        callback(get(actor), get(inBattle))
    end
    f.newManager("supervisor")
    return f
end

do
    local f = fixture()
    f.pump(0)
    local actor = f.spawn("tachy")
    local scans = f.scans[Roster.tachy.className]
    assert(f.status("tachy").state == "following")
    actor.location = point(3000)
    f.pump(0.75)
    assert(#actor.teleports == 0)
    actor.location = point(3001)
    f.pump(1)
    assert(#actor.teleports == 1 and actor.teleports[1].destination.X < f.camera.X)
    assert(f.status("tachy").state == "regrouping")
    actor.location = point(3001)
    f.blockCamera = true
    f.pump(1.25)
    local second = assert(actor.teleports[2])
    assert(second.at - actor.teleports[1].at == 0.25, "extreme range bypasses recall cooldown")
    assert(math.abs(second.destination.X - math.cos(math.rad(210)) * 300) < 0.001)
    assert(math.abs(second.destination.Y - math.sin(math.rad(210)) * 300) < 0.001)
    assert(second.destination.Z == 90 and f.scans[Roster.tachy.className] == scans)
end

do
    local f = fixture()
    f.pump(0)
    local actor = f.spawn("tachy")
    f.manager.entries.tachy.claimedAt = -math.huge -- this case is about later fights, not the entrance grace
    actor.location, actor.velocity = point(421), point(0)
    f.pump(0.75)
    assert(f.status("tachy").state == "following" and actor.lastRadius == 300)
    assert(f.manager.entries.tachy.moveRequests == 1)
    f.pump(1)
    assert(f.manager.entries.tachy.moveRequests == 1, "do not repeat active requests")
    actor.location, actor.controller.moveStatus = point(300), 0
    f.pump(1.25)
    assert(f.status("tachy").state == "idle")
    actor.location = point(304)
    f.pump(1.5)
    assert(f.manager:status() == nil, "state and 10 cm distance bucket unchanged")
    actor.location = point(306)
    f.pump(1.75)
    assert(f.status("tachy").distance == 310)
    assert(f.manager:command("set_stance", {id = "tachy", stance = "assist"}))
    f.pump(1.8)
    actor.location = point(1200)
    actor.moveType, actor.skill = 5, true
    f.pump(2)
    assert(f.status("tachy").state == "fighting" and #actor.teleports == 0)
    actor.moveType, actor.skill = 0, false
    f.pump(3.75)
    assert(#actor.teleports == 0 and f.manager:status() == nil, "recent attack inhibits stalled relocation")
    f.pump(4)
    assert(f.status("tachy").state == "following" and actor.CharacterMovement.MaxRunSpeedOverride == 760)
    f.pump(7.75)
    assert(#actor.teleports == 0)
    f.pump(8)
    assert(#actor.teleports == 1 and f.status("tachy").state == "regrouping")
end

do
    local f = fixture()
    f.pump(0)
    local tachy, raven = f.spawn("tachy"), f.spawn("raven")
    f.pump(1.25)
    f.ctx.pawn.location = point(3000)
    tachy.location, raven.location = point(3100), point(3100)
    f.pump(1.5)
    assert(#tachy.teleports == 0 and #raven.teleports == 0, "exactly 3000 cm is not an EVE jump")
    f.ctx.pawn.location = point(6001)
    f.pump(1.75)
    f.pump(2.5)
    assert(#tachy.teleports == 0 and #raven.teleports == 0, "EVE jump defers all relocation for one second")
    f.pump(2.75)
    assert(#tachy.teleports == 1 and #raven.teleports == 1)
    assert(tachy.location.X > 5000 and raven.location.X > 5000)
    assert(tachy.location.Y < 0 and raven.location.Y > 0, "use each companion's formation slot")
end

do
    local f = fixture()
    f.pump(0)
    local actor = f.spawn("tachy")
    local reads = f.reflections
    f.pump(0.75, "paused")
    assert(f.reflections == reads and #f.events == 1 and not actor.bHidden and actor.collision)
    f.pump(1, "cinematic")
    assert(actor.bHidden and not actor.collision and f.status("tachy").hidden)
    assert(table.concat(f.events, ",", 2) == "stopMove:tachy,stop:SC cinematic,hidden:true,collision:false")
    f.pump(1.25, "cinematic")
    f.pump(1.5, "paused")
    assert(#f.events == 5 and #actor.teleports == 0)
    f.pump(1.75)
    assert(not actor.bHidden and actor.collision and f.status("tachy").state == "following")
    assert(table.concat(f.events, ",", 6) == "teleport:tachy,stopMove:tachy,install:passive,hidden:false,collision:true")
end

do
    local f = fixture()
    f.pump(0)
    local actor = f.spawn("tachy")
    f.teleportOffset = 150
    local recall = assert(f.manager:command("recall", {id = "tachy"}))
    f.pump(0.5)
    local ok, code = recall()
    assert(ok == false and code == "teleport_failed" and #actor.teleports == 1)
    recall = assert(f.manager:command("recall", {id = "tachy"}))
    f.pump(0.75)
    ok, code = recall()
    assert(ok == false and code == "cooldown" and #actor.teleports == 1)
    f.teleportOffset = 149
    recall = assert(f.manager:command("recall", {id = "tachy"}))
    f.pump(5.5)
    ok, code = recall()
    assert(ok and code == "ok" and #actor.teleports == 2)
end

do
    local f = fixture()
    f.pump(0)
    local actor = f.spawn("tachy")
    assert(#f.registrations == 1 and f.manager:features().battleHook)
    assert(#f.installs == 1 and f.installs[1].mode == "passive")
    f.battle(actor, true)
    f.pump(0.75)
    assert(#f.installs == 1, "other characters do not drive EVE's battle state")
    f.battle(f.ctx.pawn, true)
    assert(#f.installs == 1, "hook callback only records the boolean")
    f.pump(1)
    assert(#f.installs == 2 and f.installs[2].mode == "retaliate")
    f.battle(f.ctx.pawn, true)
    f.pump(1.25)
    assert(#f.installs == 2)
    f.battle(f.ctx.pawn, false)
    f.pump(1.5)
    assert(#f.installs == 3 and f.installs[3].mode == "passive")
    f.config = Config.parse('{"sprint":false}')
    f.manager:configure(f.config)
    f.pump(1.75)
    assert(#f.installs == 3 and actor.CharacterMovement.MaxRunSpeedOverride == 520, "run speed applies without catch-up")
    local ack = assert(f.manager:command("set_stance", {id = "tachy", stance = "assist"}))
    f.pump(2)
    assert(ack() and #f.drops == 1 and not f.manager:features().battleHook)
    assert(f.installs[4].mode == "assist" and f.writes[#f.writes].stance.tachy == "assist")
end

do
    local f = fixture({noHook = true})
    f.pump(0)
    f.spawn("tachy")
    assert(not f.manager:features().battleHook and f.installs[1].mode == "passive")
    f.pump(0.75)
    assert(#f.installs == 1)
end

do
    local f = fixture()
    f.pump(0)
    local original = f.spawn("tachy")
    original.valid = false
    f.pump(0.75)
    local squad, notices = f.manager:status()
    local down = squad[1]
    assert(down.state == "down" and down.reviveRemaining == 20)
    assert(notices[2].action == "down" and notices[2].code == "ok" and notices[2].at == 0.75)
    assert(original.CharacterMovement.MaxRunSpeedOverride == 150)
    f.pump(2.75)
    assert(f.status("tachy").reviveRemaining == 18 and #f.requests == 1)
    f.pump(20.5)
    assert(#f.requests == 1)
    f.pump(20.75)
    assert(#f.requests == 2 and f.status("tachy").state == "spawning")
    f.pump(21.25)
    local replacement = f.requests[2].actor
    squad, notices = f.manager:status()
    assert(replacement ~= original and squad[1].state == "following")
    assert(notices[3].action == "revive" and notices[3].code == "ok" and notices[3].id == "tachy")
    replacement.location = point(50000)
    f.pump(21.5)
    assert(f.manager.entries.tachy.actor == replacement, "500 meters exactly is not a down state")
    replacement.location = point(50001)
    local warps = #replacement.teleports
    f.pump(21.75)
    assert(f.status("tachy").state == "down" and #replacement.teleports == warps and not replacement.valid)
    f.pump(41.5)
    assert(#f.requests == 2 and f.invalidAccesses == 0)
    f.pump(41.75)
    f.pump(42.25)
    assert(#f.requests == 3 and f.status("tachy").state == "following")
end

do
    local config = Config.parse('{"companions":{"tachy":{"survival":{"revive_delay":5}}}}')
    local f = fixture({config = config})
    f.pump(0)
    local actor = f.spawn("tachy")
    actor.valid = false
    f.pump(0.75)
    f.suppressSpawn = true
    f.pump(5.75)
    assert(#f.requests == 2 and f.status("tachy").state == "spawning")
    f.newManager("reloaded-revive", f.manager:handoff())
    local returned = f.actor("tachy", f.requests[2].location, f.ctx)
    f.notifications[Roster.tachy.classPath](returned)
    f.pump(6)
    f.pump(7.75)
    assert(#f.requests == 2 and f.status("tachy").state == "lost")
    assert(not f.scans[Roster.tachy.className], "interrupted arrivals need a creation notice for cleanup")
    f.suppressSpawn = false
    f.pump(9.5)
    assert(#f.requests == 2, "a settled summon is not replayed at once")
    f.pump(9.75)
    f.pump(10.25)
    assert(#f.requests == 3 and f.status("tachy").state == "following",
        "the revive interrupted by a reload returns once its summon is settled")
end

do
    local config = Config.parse('{"restore_squad":true,"companions":{"tachy":{"survival":{"revive":false}}}}')
    local f = fixture({config = config})
    f.pump(0)
    local actor = f.spawn("tachy")
    actor.valid = false
    f.pump(0.75, "cinematic")
    assert(f.manager.entries.tachy.actor == actor and f.manager.entries.tachy.state ~= "down")
    f.pump(1)
    local squad, notices = f.manager:status()
    assert(#squad == 0 and not f.writes[#f.writes].active.tachy)
    assert(notices[2].action == "down" and notices[2].id == "tachy", "defeat is reported with revival off")
    f.pump(25)
    f.ctx = f.scene()
    f.pump(26)
    f.pump(30)
    assert(#f.requests == 1, "revive disabled clears squad recovery, even across map changes")
end

do
    local config = Config.parse('{"restore_squad":true,"companions":{"tachy":{"survival":{"revive_delay":5}}}}')
    local f = fixture({config = config})
    f.pump(0)
    local actor = f.spawn("tachy")
    actor.valid = false
    f.pump(0.75)
    assert(f.status("tachy").reviveRemaining == 5)
    local manual = assert(f.manager:command("summon", {id = "tachy"}))
    f.pump(1)
    local ok, code = manual()
    assert(not ok and code == "already_active")
    f.ctx = f.scene()
    f.pump(1.25)
    f.newManager("reloaded-down", f.manager:handoff())
    f.pump(1.5)
    f.pump(5.5)
    assert(#f.requests == 1 and f.status("tachy").reviveRemaining == 1)
    f.airborne = true
    f.pump(5.75)
    assert(#f.requests == 1 and f.status("tachy").state == "down")
    f.airborne = false
    f.pump(7.5)
    assert(#f.requests == 1, "blocked placement retries on a later pump")
    f.pump(7.75)
    f.pump(8.25)
    assert(#f.requests == 2 and f.status("tachy").state == "following")
    assert(f.requests[2].actor.world == f.ctx.world and f.requests[2].actor.location.Z == 90)

    f.requests[2].actor.valid = false
    f.pump(8.5)
    local dismissed = assert(f.manager:command("dismiss", {id = "tachy"}))
    f.pump(8.75)
    assert(dismissed() and #f.manager:status() == 0)
    f.pump(15)
    assert(#f.requests == 2, "dismiss cancels a down companion's automatic return")
end

do
    local f = fixture()
    f.pump(0)
    local actor = f.spawn("tachy")
    f.ctx = f.scene()
    actor.valid = false
    f.pump(0.75)
    assert(f.status("tachy").state == "lost", "map transition is ordinary squad recovery")
    f.pump(2.75)
    f.pump(3.25)
    assert(#f.requests == 2 and f.status("tachy").state == "following")
end

do
    local content = '{"active":{"tachy":true,"raven":true},"stance":{"raven":"passive"}}'
    local f = fixture({content = content, config = Config.parse('{"restore_squad":true}')})
    f.pump(0)
    f.pump(1.75)
    f.pump(2, "paused")
    f.pump(2.25)
    f.pump(4)
    assert(#f.requests == 0, "requires two continuous playable seconds")
    f.pump(4.25)
    f.pump(4.75)
    f.pump(5)
    assert(#f.requests == 1)
    f.pump(5.125)
    f.pump(5.625)
    assert(#f.requests == 2 and f.status("raven").stance == "passive")
    assert(f.requests[2].at - f.requests[1].at >= 0.3)

    local previous = f.requests[1].actor
    f.ctx = f.scene()
    f.pump(6)
    assert(f.status("tachy").state == "lost")
    f.pump(7.75)
    assert(#f.requests == 2)
    f.pump(8)
    f.pump(8.5)
    assert(#f.requests == 3 and f.requests[3].actor ~= previous)
    assert(f.requests[3].actor.world == f.ctx.world and #previous.teleports == 0)
    f.pump(8.875)
    f.pump(9.375)
    assert(#f.requests == 4 and f.status("raven").stance == "passive")

    local config = Config.defaults()
    config.restore_squad = false
    local disabled = fixture({content = content, config = config})
    disabled.pump(0)
    disabled.pump(10)
    assert(#disabled.requests == 0 and #disabled.manager:status() == 0)
end

do
    local f = fixture()
    f.pump(0)
    local tachy, raven = f.spawn("tachy"), f.spawn("raven")
    local uid = f.status("tachy").uid
    local recalled = assert(f.manager:command("recall", {id = "tachy"}))
    f.pump(1)
    assert(recalled() and #tachy.teleports == 1)
    local ignored = f.actor("tachy", point(5), f.ctx)
    ignored.Tags[1] = fname("StellarCompanions:other-session")
    local far = f.actor("tachy", point(50001), f.ctx)
    far.Tags[1] = fname("StellarCompanions:" .. uid)
    local previous = {}
    for _, id in ipairs(Roster.order) do previous[id] = f.scans[Roster[id].className] or 0 end
    f.newManager("reloaded", f.manager:handoff())
    assert(tachy.CharacterMovement.MaxRunSpeedOverride == 150 and raven.CharacterMovement.MaxRunSpeedOverride == 150)
    f.pump(1.25)
    assert(f.status("tachy").uid == uid and #f.requests == 2)
    assert(f.installs[3].actor == tachy and f.installs[4].actor == raven)
    for _, id in ipairs(Roster.order) do
        assert((f.scans[Roster[id].className] or 0) == previous[id])
    end
    tachy.location = point(2999)
    f.pump(4)
    assert(#f.requests == 2 and #tachy.teleports == 1, "reload preserves identity and teleport cooldown")
    tachy.location = point(3001)
    f.pump(6)
    assert(#tachy.teleports == 2)
    assert(f.invalidAccesses == 0)
end

do
    local f = fixture()
    f.pump(0)
    local actor = f.spawn("tachy")
    f.pump(0.75, "cinematic")
    assert(f.status("tachy").hidden)
    f.newManager("reloaded-cinematic", f.manager:handoff())
    f.pump(1, "cinematic")
    assert(f.status("tachy").hidden and #f.installs == 1 and #f.requests == 1)
    f.pump(1.25)
    assert(f.status("tachy").state == "following" and f.installs[2].actor == actor and #f.requests == 1)
end

do
    local f = fixture()
    f.pump(0)
    local actor = f.spawn("tachy")
    f.manager:configure(Config.parse(
        '{"companions":{"tachy":{"stance":"assist","follow":"far","sprint":false,"regroup":false}}}'))
    f.pump(0.75)
    assert(#f.installs == 2 and f.installs[2].mode == "assist")
    actor.location, actor.velocity = point(800), point(0)
    f.pump(1)
    assert(actor.lastRadius == 400 and actor.CharacterMovement.MaxRunSpeedOverride == 520)
    f.pump(4.25)
    assert(#actor.teleports == 0, "disabled regroup still teleported a stalled companion")
    actor.location = point(3001)
    f.pump(4.5)
    assert(#actor.teleports == 1, "extreme range still requires a fallback")
end

do
    local f = fixture()
    f.pump(0)
    local tachy, raven = f.spawn("tachy"), f.spawn("raven")
    local ctx, initialReads = f.ctx, f.yawReads
    f.pump(1.25)
    assert(f.yawReads == initialReads + 1, "share one camera read across the squad")
    assert(tachy.CharacterMovement.MaxRunSpeedOverride == 520 and raven.CharacterMovement.MaxRunSpeedOverride == 560)

    f.ctx = nil
    f.pump(1.5, "none")
    assert(tachy.CharacterMovement.MaxRunSpeedOverride == 150 and raven.CharacterMovement.MaxRunSpeedOverride == 150)
    f.ctx = ctx
    f.pump(1.75)
    assert(tachy.CharacterMovement.MaxRunSpeedOverride == 520 and raven.CharacterMovement.MaxRunSpeedOverride == 560)
end

do
    -- A new session with the default settings starts without companions.
    local content = '{"active":{"tachy":true,"raven":true}}'
    local f = fixture({content = content})
    f.pump(0)
    f.pump(2.5)
    f.pump(5)
    assert(#f.requests == 0, "restore_squad is off by default")
end

do
    -- EVE's IsBattle() poll switches a retaliate companion to its combat tree without the hook.
    local f = fixture()
    f.pump(0)
    local actor = f.spawn("tachy")
    actor.location, actor.velocity = point(200), point(0)
    f.pump(0.75)
    assert(f.installs[#f.installs].mode == "passive")
    f.ctx.pawn.IsBattle = function() return true end
    f.pump(1)
    assert(f.installs[#f.installs].mode == "retaliate", "polled battle state installs the combat tree")
    f.ctx.pawn.IsBattle = function() return false end
    f.pump(1.25)
    assert(f.installs[#f.installs].mode == "passive")
end

do
    local f = fixture({noHook = true})
    f.pump(0)
    local actor = f.spawn("tachy")
    actor.location, actor.velocity = point(200), point(0)
    f.ctx.pawn.IsBattle = function() return false end
    f.ctx.pawn.skill = true
    f.pump(0.75)
    assert(f.installs[#f.installs].mode == "retaliate", "EVE's first skill begins retaliation")
    f.pump(1.25)
    f.ctx.pawn.skill = false
    f.pump(7)
    assert(f.installs[#f.installs].mode == "retaliate")
    f.pump(7.25)
    assert(f.installs[#f.installs].mode == "passive", "the skill signal expires six seconds after the last true sample")
end

for mode = 3, 6 do
    local f = fixture()
    f.pump(0)
    local actor = f.spawn("tachy")
    actor.location = point(1200)
    f.pump(0.75)
    local entry = f.manager.entries.tachy
    assert(entry.moveRequests == 1 and entry.follow.stallSince ~= nil)
    f.ctx.pawn.CharacterMovement.MovementMode = mode
    f.pump(1)
    f.pump(1.75)
    assert(not f.manager.movementWaiting and entry.follow.stallSince ~= nil)
    f.pump(2)
    assert(f.manager.movementWaiting and entry.follow.stallSince == nil and entry.follow.request == nil)
    local moves = entry.moveRequests
    f.pump(8)
    assert(entry.moveRequests == moves and entry.follow.stallSince == nil and #actor.teleports == 0)
    actor.location = point(200)
    f.pump(8.25)
    f.pump(9.5)
    assert(entry.follow.stillSince == nil and entry.moveRequests == moves, "waiting suppresses standing requests")
    actor.location = point(3001)
    local recall = assert(f.manager:command("recall", {id = "tachy"}))
    f.pump(9.75)
    local ok, code = recall()
    assert(not ok and code == "not_grounded" and #actor.teleports == 0)
    f.ctx.pawn.CharacterMovement.MovementMode = mode % 2 + 1
    f.pump(10)
    f.pump(10.75)
    assert(f.manager.movementWaiting and #actor.teleports == 0 and entry.moveRequests == moves)
    f.pump(11)
    assert(not f.manager.movementWaiting and #actor.teleports == 1)
end

do
    local f = fixture()
    f.pump(0)
    local actor = f.spawn("tachy")
    f.ctx.pawn.CharacterMovement.MovementMode = 6
    f.pump(0.75, "cinematic")
    f.pump(1.75, "cinematic")
    assert(f.manager.movementWaiting and actor.bHidden)
    f.ctx.pawn.CharacterMovement.MovementMode = 1
    f.pump(2)
    f.pump(2.75)
    assert(#actor.teleports == 0 and actor.bHidden)
    f.pump(3)
    assert(#actor.teleports == 1 and not actor.bHidden, "cinematic return waits for normal movement")
end

do
    -- Pass-through: both root components ignore the other actor; dismissal releases the pair.
    local f = fixture()
    f.pump(0)
    local actor = f.spawn("tachy")
    local function component()
        return {valid = true, ignored = {}, IsValid = function(self) return self.valid end,
            IgnoreActorWhenMoving = function(self, other, on) self.ignored[other] = on end}
    end
    local own, eves = component(), component()
    actor.K2_GetRootComponent = function() return own end
    f.ctx.pawn.K2_GetRootComponent = function() return eves end
    actor.location, actor.velocity = point(200), point(0)
    f.pump(0.75)
    assert(own.ignored[f.ctx.pawn] == true and eves.ignored[actor] == true, "pass-through applied both ways")
    assert(f.manager:command("dismiss", {id = "tachy"}))
    f.pump(1)
    assert(own.ignored[f.ctx.pawn] == false and eves.ignored[actor] == false, "released on dismissal")
end

do
    -- A companion the game leaves hidden outside cutscenes is shown again after 2 seconds.
    local f = fixture()
    f.pump(0)
    local actor = f.spawn("tachy")
    actor.location, actor.velocity = point(200), point(0)
    f.pump(0.75)
    actor.bHidden = true
    f.pump(1)
    f.pump(2.75)
    assert(actor.bHidden == true, "not before 2 seconds")
    f.pump(3)
    assert(actor.bHidden == false, "watchdog shows the companion again")
end

do
    local f = fixture()
    f.pump(0)
    local actor = f.spawn("tachy")
    local entry = f.manager.entries.tachy
    actor.location = point(1500)
    f.pump(0.75)
    assert(entry.moveRequests == 1 and entry.follow.stallSince ~= nil)

    local stop = actor.controller.StopMovement
    actor.controller.StopMovement = function() return false end
    local ok, code = f.hold("tachy")
    assert(not ok and code == "not_playable" and not entry.holding)
    actor.controller.StopMovement = stop
    local _, data
    ok, code, _, data = f.hold("tachy")
    assert(ok and code == "ok" and data.holding and actor.controller.moveStatus == 0)
    assert(f.events[#f.events] == "stopMove:tachy", "hold cancels our path and leaves the tree running")
    local squad, notices = f.manager:status()
    assert(squad[1].state == "holding" and squad[1].holding == true)
    assert(notices[2].action == "hold" and notices[2].code == "not_playable")
    assert(notices[3].action == "hold" and notices[3].code == "ok" and notices[3].at == 0.75)

    f.battle(f.ctx.pawn, true)
    f.pump(6)
    assert(f.installs[#f.installs].mode == "guard", "a held companion defends without a pursuit path")
    assert(entry.follow.stallSince == nil and entry.moveRequests == 1 and #actor.teleports == 0)
    actor.location = point(50100)
    f.pump(6.25)
    assert(actor.valid and entry.state == "holding" and #actor.teleports == 0,
        "distance alone does not relocate or declare defeat while holding")

    actor.location = point(200)
    f.battle(f.ctx.pawn, false)
    f.pump(6.5)
    f.pump(8)
    assert(entry.moveRequests == 1 and entry.follow.stillSince == nil, "holding suppresses side placement")
    f.pump(8.25, "cinematic")
    local hidden = f.status("tachy")
    assert(hidden.state == "hidden" and hidden.holding)
    f.pump(8.5)
    assert(not actor.bHidden and #actor.teleports == 0 and f.status("tachy").state == "holding")

    local recall = assert(f.manager:command("recall", {id = "tachy"}))
    f.pump(8.75)
    assert(recall() and #actor.teleports == 1 and entry.holding, "explicit recall relocates a held companion")
end

do
    local f = fixture()
    f.pump(0)
    local tachy = f.spawn("tachy")
    local raven = f.spawn("raven")
    local entries = f.manager.entries
    assert(f.hold("tachy") and entries.tachy.holding and not entries.raven.holding)
    assert(f.hold() and entries.raven.holding, "all hold also fills a mixed squad")
    f.manager:queueKey("hold", {})
    f.pump(1.25)
    assert(not entries.tachy.holding and not entries.raven.holding, "all-hold hotkey resumes a held squad")
    local _, notices = f.manager:status()
    assert(notices[#notices - 1].action == "follow" and notices[#notices].action == "follow")

    assert(f.hold())
    f.pump(1.5)
    f.ctx.pawn.location = point(4000)
    f.pump(1.75)
    assert(not entries.tachy.holding and not entries.raven.holding)
    assert(#tachy.teleports == 0 and #raven.teleports == 0, "travel delay still applies before relocation")
    f.pump(2.75)
    assert(#tachy.teleports == 1 and #raven.teleports == 1)
    _, notices = f.manager:status()
    assert(notices[#notices - 1].action == "recall" and notices[#notices].action == "recall")

    assert(f.hold())
    f.ctx = f.scene()
    f.pump(3)
    assert(not entries.raven.holding and not entries.tachy.holding, "changing maps clears holds")
    f.pump(5)
    f.pump(5.5)
    assert(#f.requests == 3 and f.requests[3].actor.world == f.ctx.world)
    _, notices = f.manager:status()
    assert(notices[#notices].action == "summon" and notices[#notices].code == "ok")
end

do
    local f = fixture()
    f.pump(0)
    local actor = f.spawn("tachy")
    assert(f.hold("tachy"))
    f.newManager("reloaded-hold", f.manager:handoff())
    f.pump(0.75)
    local entry = f.manager.entries.tachy
    assert(entry.actor == actor and entry.holding and entry.state == "holding")
    f.ctx.pawn.CharacterMovement.MovementMode = 6
    f.pump(1, "cinematic")
    f.pump(2, "cinematic")
    f.ctx.pawn.location = point(6000)
    f.ctx.pawn.CharacterMovement.MovementMode = 1
    f.pump(2.25)
    assert(f.manager.movementWaiting and not entry.holding and entry.follow:travelPending())
    assert(actor.bHidden and #actor.teleports == 0)
    f.pump(3.25)
    assert(not actor.bHidden and #actor.teleports == 1 and not entry.follow:travelPending())
end

do
    local f = fixture()
    f.pump(0)
    f.manager:queueKey("recall_all", {})
    f.pump(0.25)
    f.pump(0.75)
    f.pump(1.25)
    local _, notices = f.manager:status()
    assert(#notices == 1 and notices[1].id == "all" and notices[1].action == "recall")
    assert(notices[1].code == "not_active", "an empty recall hotkey still has feedback")
    f.manager:queueKey("toggle", {id = "tachy"})
    f.pump(1.5)
    f.pump(2)
    f.manager:queueKey("toggle", {id = "tachy"})
    f.pump(2.25)
    _, notices = f.manager:status()
    assert(notices[2].action == "summon" and notices[2].code == "ok")
    assert(notices[3].action == "dismiss" and notices[3].code == "ok")

    local snapshot = notices
    for i = 1, 10 do
        f.pump(2.25 + i * 0.25)
        local ok, code = f.manager:command("hold", {id = "unknown"})
        assert(not ok and code == "invalid_id")
    end
    _, notices = f.manager:status()
    assert(#snapshot == 3 and #notices == 8 and f.manager:status() == nil)
    for i, event in ipairs(notices) do
        assert(event.seq == i + 5 and event.id == "all" and event.action == "hold" and event.code == "invalid_id")
        assert(event.at == 2.75 + i * 0.25)
    end
end

do
    -- An automatic return interrupted by a pause is retried once its summon is settled.
    local f = fixture({content = '{"active":{"tachy":true}}', config = Config.parse('{"restore_squad":true}')})
    f.pump(0)
    f.suppressSpawn = true
    f.pump(2)
    assert(#f.requests == 1 and f.status("tachy").state == "spawning")
    f.pump(3, "paused")
    f.pump(4.5, "paused")
    local entry = f.manager.entries.tachy
    assert(f.status("tachy").state == "lost" and entry.restoreAt == math.huge and f.manager.interruptedSpawn)
    f.suppressSpawn = false
    local late = f.actor("tachy", f.requests[1].location, f.ctx)
    f.notifications[Roster.tachy.classPath](late)
    f.pump(5)
    assert(not late:IsValid())
    assert(not f.manager.interruptedSpawn and entry.restoreAt == 7)
    f.pump(6.75)
    assert(#f.requests == 1)
    f.pump(7)
    f.pump(7.5)
    assert(#f.requests == 2 and f.status("tachy").state == "following")
end

do
    -- Expiry of a watch cannot prove the original native request failed.
    local f = fixture({content = '{"active":{"tachy":true}}', config = Config.parse('{"restore_squad":true}')})
    f.suppressSpawn = true
    f.pump(0)
    f.pump(2)
    f.pump(4)
    assert(#f.requests == 1 and f.manager.entries.tachy.restoreAt == math.huge and #f.manager.lateSpawns == 1)
    f.pump(13.75)
    assert(#f.requests == 1, "no retry while the late-arrival watch is open")
    for _, at in ipairs({14, 16, 18, 28, 30, 32, 42, 44, 60}) do f.pump(at) end
    assert(#f.requests == 1 and f.status("tachy").state == "lost" and #f.manager.lateSpawns == 0)
end

do
    -- A long jump during special movement is travel, not a defeat.
    local f = fixture()
    f.pump(0)
    local actor = f.spawn("tachy")
    f.ctx.pawn.CharacterMovement.MovementMode = 3
    f.pump(0.75)
    f.pump(1.75)
    assert(f.manager.movementWaiting)
    f.ctx.pawn.location = point(60000)
    f.pump(2)
    local entry = f.manager.entries.tachy
    assert(actor.valid and entry.actor == actor and entry.state ~= "down" and entry.follow:travelPending())
    f.ctx.pawn.CharacterMovement.MovementMode = 1
    f.pump(2.25)
    assert(f.manager.movementWaiting and #actor.teleports == 0)
    f.pump(3.25)
    assert(not f.manager.movementWaiting and #actor.teleports == 1 and actor.location.X > 59000)
    assert(f.status("tachy").state ~= "down" and f.invalidAccesses == 0)
end

do
    -- A companion hidden for a cutscene and then found far away is destroyed, not left behind.
    local f = fixture()
    f.pump(0)
    local actor = f.spawn("tachy")
    f.pump(0.75, "cinematic")
    assert(actor.bHidden and f.manager.entries.tachy.hidden)
    actor.location = point(60000)
    f.pump(1)
    assert(not actor.valid and f.events[#f.events] == "destroy:tachy")
    assert(f.status("tachy").state == "down" and actor.CharacterMovement.MaxRunSpeedOverride == 150)
end

print("companion supervision passed")

do
    local f = fixture()
    f.pump(0)
    local actor = f.spawn("tachy")
    actor.location = point(200)
    f.ctx.pawn.IsBattle = function() return true end
    f.battle(f.ctx.pawn, true)
    f.pump(1)
    assert(f.manager.entries.tachy.installed == "retaliate")
    f.battle(f.ctx.pawn, false)
    f.pump(1.25)
    assert(f.manager.entries.tachy.installed == "passive")
    f.ctx.pawn.IsBattle = function() return false end
    f.pump(1.5)
    f.ctx.pawn.IsBattle = function() return true end
    f.pump(1.75)
    assert(f.manager.entries.tachy.installed == "retaliate", "a fresh entry still works")
    -- Mid-fight phase event firing Event_ChangeBattleState(false) while EVE IsBattle() remains true
    -- must expire after 3s instead of leaving retaliate companions stuck in passive forever.
    f.battle(f.ctx.pawn, false)
    f.pump(2.0)
    assert(f.manager.entries.tachy.installed == "passive")
    f.pump(4.75)
    assert(f.manager.entries.tachy.installed == "passive")
    f.pump(5.25)
    assert(f.manager.entries.tachy.installed == "retaliate", "ongoing IsBattle() resumes retaliate after 3s")
end

do
    local f = fixture()
    f.pump(0)
    local actor = f.spawn("scarlet")
    actor.location, actor.velocity = point(200), point(0)
    actor.bHidden, actor.skill = true, true
    for i = 4, 16 do f.pump(i / 4) end
    assert(actor.bHidden, "do not reveal a native blink")
    actor.skill = false
    f.pump(4.25)
    f.pump(6)
    assert(actor.bHidden)
    f.pump(6.25)
    assert(not actor.bHidden, "recover a persistently hidden actor once the skill ends")
end

do
    local f = fixture()
    f.pump(0)
    f.spawn("tachy")
    local done = assert(f.manager:command("set_stance", {id = "tachy", stance = "assist"}))
    f.pump(0.75)
    assert(done())
    f.ctx.pawn.CharacterMovement.MovementMode = 4
    f.pump(1)
    f.pump(2)
    assert(f.manager.movementWaiting and f.manager.entries.tachy.installed == "passive")
    f.ctx.pawn.CharacterMovement.MovementMode = 1
    f.pump(2.25)
    f.pump(3.25)
    assert(f.manager.entries.tachy.installed == "assist", "restore requested stance on landing")
end

do
    local f = fixture()
    f.pump(0)
    local actor = f.spawn("tachy")
    local order = f.manager:command("set_stance", {id = "tachy", stance = "assist"})
    f.pump(0.75)
    assert(order())
    local target = f.ctx.pawn
    actor.GetLockOnTargetCharacter = function() return target end
    actor.location, actor.velocity = point(220), point(0)
    f.pump(1)
    f.pump(1.5)
    assert(f.manager.entries.tachy.installed == "passive", "suppress an observed player lock")
    target = nil
    f.pump(2)
    f.pump(2.75)
    assert(f.manager.entries.tachy.installed == "assist")
end

do
    local f = fixture()
    f.pump(0)
    local actor = f.spawn("tachy")
    f.ctx.pawn.velocity, actor.location, actor.velocity = point(0), point(0), point(0)
    f.slotZ = -300
    f.pump(0.75)
    f.pump(1.75)
    local entry = f.manager.entries.tachy
    assert(entry.moveRequests == 0 and entry.follow.standAttempts == 1, "lower balcony was rejected")
    f.slotZ, f.blockStation = 0, true
    f.pump(2.8)
    assert(entry.moveRequests == 0 and entry.follow.stood and f.sideRays == 1, "blocked alternative was rejected")
    f.pump(8)
    assert(f.sideRays == 1, "at most two cosmetic attempts per stop")
end

do
    local f = fixture()
    f.pump(0)
    local actor = f.spawn("tachy")
    actor.skill = true
    actor.controller.moveStatus = 3
    assert(f.hold("tachy"))
    assert(actor.controller.moveStatus == 3, "a hold order should let the authored move finish")
    f.pump(0.75)
    actor.skill = false
    f.pump(1)
    assert(actor.controller.moveStatus == 0 and f.manager.entries.tachy.holding,
        "finish canceling the old native path after recovery")
end

do
    local f = fixture()
    f.pump(0)
    local actor = f.spawn("tachy")
    actor.location, actor.velocity = point(700), point(0)
    local calls = 0
    actor.controller.MoveToActor = function()
        calls = calls + 1
        return 1
    end
    for i = 3, 13 do f.pump(i / 4) end
    assert(calls == 1, "honor native AlreadyAtGoal while the formation is stationary")
    f.ctx.pawn.location = point(-150)
    f.pump(3.75)
    assert(calls == 2, "moving away from native reach must restart the follow path")
end
