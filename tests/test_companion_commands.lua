package.path = "runtime/Scripts/?.lua;" .. package.path

local json = require("sc_json")
local Config = require("sc_config")
local roster = require("sc_roster")
local guestClass = "/Script/SB.SBCharacter"
local guests = {
    M_Mann = {id = "guest", characterRow = "M_Mann", characterId = 59010, boss = true},
    N_Adam = {id = "guest", characterRow = "N_Adam", characterId = 30140},
}
local installs = {}
local tree = {}
function tree.install(actor, definition, stance, uid, skills, untargetable, reduceImpact)
    installs[#installs + 1] = {actor = actor, id = definition.id, stance = stance, uid = uid,
        form = definition.form, skills = skills, untargetable = untargetable, reduceImpact = reduceImpact}
    assert(stance == "passive" or #skills > 0)
    assert(actor.rowIsRestored(), "CharacterTable must be restored before starting the tree")
    if actor.onInstall then actor.onInstall() end
    if actor.treeError then return nil, actor.treeError end
    return true
end
function tree.installNative(actor, asset)
    installs[#installs + 1] = {actor = actor, id = "guest", stance = "native", asset = asset}
    assert(actor.rowIsRestored(), "CharacterTable must be restored before starting the native tree")
    if actor.nativeTreeError then return nil, actor.nativeTreeError end
    return true
end
package.loaded.sc_tree = tree
package.loaded.sc_skills = {new = function(env)
    return {prepare = function(_, definition)
        assert(definition.id ~= "guest", "guests must never audit attack skills")
        return env.noApprovedSkills and {} or {definition.skills[1]}
    end}
end}
local Companions = require("sc_companions")

local function fname(value)
    return {ToString = function() return value end}
end

local function valid(fields)
    fields.IsValid = function(self) return not self.destroyed end
    return fields
end

local function copy(vec, x, y, z)
    return {X = vec.X + (x or 0), Y = vec.Y + (y or 0), Z = vec.Z + (z or 0)}
end

local function fixture()
    local f = {ms = 0, writes = {}, scans = {}, requests = {}, projections = {}, teleports = {}, deaths = {},
        logs = {}, actors = {}, nav = true, grounded = true, dlc = true, saved = nil, nextAddress = 400,
        notifications = {}, treeLookups = {}, treeAssets = {}}
    local ids, rows, originals = {}, {}, {}
    local classes, stance = {}, {}
    for _, id in ipairs(roster.order) do
        for _, def in ipairs(roster[id].forms) do
            ids[def.characterId] = def
            originals[def.characterRow] = {tribe = def.boss and "Monster" or "NPC", actorType = def.boss and 4 or 2}
            local original = originals[def.characterRow]
            rows[def.characterRow] = {ID = def.characterId, Tribe = fname(original.tribe), ActorType = original.actorType,
                MaxHP = 1000.0, HPRegenPerSecond = 5.0, PhysicAttackPower = 150.0}
            f.actors[def.className], classes[def.classPath] = {}, valid{}
            stance[def.characterRow] = {ID = def.characterId, RunSpeed = 150, JoggingRunSpeed = 175, WalkSpeed = 90}
        end
    end
    for row, def in pairs(guests) do
        ids[def.characterId] = def
        local original = {tribe = def.boss and "Monster" or "TribeNoCheck", actorType = def.boss and 4 or 2}
        originals[row] = original
        rows[row] = {ID = def.characterId, Tribe = fname(original.tribe), ActorType = original.actorType,
            MaxHP = 1000.0, HPRegenPerSecond = 5.0, PhysicAttackPower = 150.0}
    end
    rows.M_Mann.DefaultStanceAlias = fname("Mann_Sword")
    rows.N_Adam.DefaultStanceAlias = fname("Adam_Idle")
    rows.N_Adam.BehaviorTreeRes = "/Game/GameDesign/Combat/BehaviorTree/NPC/N_Default_AI"
    f.rows, f.originals = rows, originals
    f.stance = stance
    local world = valid{GetAddress = function() return 100 end}
    local movement = valid{IsMovingOnGround = function() return f.grounded end}
    local pawn = valid{GetAddress = function() return 101 end, GetMovementComponent = function() return movement end,
        K2_GetActorLocation = function() return {X = 1000, Y = 2000, Z = 40} end,
        K2_GetActorRotation = function() return {Yaw = 0} end}
    local nav = valid{K2_ProjectPointToNavigation = function(_, context, point, out, navData, filter, extent)
        assert(context == pawn and navData == nil and filter == nil)
        -- EVE's ground (extent Z 200) always resolves; candidates (extent Z 120) are counted.
        if extent.Z == 200 then out.ProjectedLocation = {X = point.X, Y = point.Y, Z = 33}; return true end
        assert(extent.X == 80 and extent.Y == 80 and extent.Z == 120)
        f.projections[#f.projections + 1] = point
        if f.nav == false or f.nav == "try-next" and #f.projections == 1 then return false end
        out.ProjectedLocation = {X = point.X, Y = point.Y, Z = 33}
        return true
    end,
    FindPathToLocationSynchronously = function(_, context, from, to)
        assert(context == pawn)
        local length = math.sqrt((from.X - to.X)^2 + (from.Y - to.Y)^2)
        return valid{IsPartial = function() return false end, GetPathLength = function() return length end}
    end}
    local tableObject = valid{FindRow = function(_, name) return rows[name] end}
    function f:add(id, location, options)
        options = options or {}
        local def = assert(guests[id] or roster.select(id, options.form))
        self.nextAddress = self.nextAddress + 1
        local address = options.address or self.nextAddress
        local tags = setmetatable({}, {__newindex = function(tags, i, value)
            assert(type(value) == "table" and type(value.ToString) == "function", "Actor Tags use FName elements")
            if not options.dropTag then rawset(tags, i, value) end
        end})
        local tribe = self.manager and self.manager.config.tribe_mode == "drone" and "Drone" or "NPC"
        local actor = valid{Tags = tags,
            BroadcastSpawnInfo = {CharacterDataId = options.characterId ~= nil and options.characterId or def.characterId},
            Tribe = fname(options.tribe or tribe), pos = copy(location),
            bHidden = options.hidden == true, treeError = options.treeError,
            GetCurrentStanceName = options.stance and function() return fname(options.stance) end or nil,
            rowIsRestored = function() return f:rowIsRestored(id, def.form) end,
            CharacterMovement = valid{MaxRunSpeedOverride = 150},
            GetAddress = function() return address end, GetWorld = function() return world end,
            K2_GetActorLocation = function(self) return self.pos end,
            SetActorHiddenInGame = function(self, hidden) self.bHidden = hidden end,
            GetActorEnableCollision = function(self) return self.collision end,
            SetActorEnableCollision = function(self, collision, fast) assert(fast == false); self.collision = collision end,
            GetVelocity = function() return {X = 0, Y = 0, Z = 0} end, GetLastMoveType = function() return 0 end,
            BrainComponent = valid{StopLogic = function(_, reason) options.stopped = reason end},
            K2_DestroyActor = function(self)
                if options.rejectDestroy then return false end
                assert(self.CharacterMovement.MaxRunSpeedOverride == 150, "restore pooled speed before destruction")
                f.deaths[#f.deaths + 1] = {time = f.ms, id = id, actor = self, stopped = options.stopped}
                self.destroyed = true
            end,
            K2_TeleportTo = function(self, point, rot)
                f.teleports[#f.teleports + 1] = {time = f.ms, actor = self, id = id, point = point, rotation = rot}
                if options.rejectTeleport then return false end
                self.pos = copy(point, options.badReadback and 150 or 0)
                return true
            end,
        }
        if def.className then table.insert(self.actors[def.className], actor) end
        if self.notifications[def.classPath] and not options.suppressNotification then
            self.notifications[def.classPath](actor)
        end
        if self.notifications[guestClass] and not options.suppressNotification then
            self.notifications[guestClass](actor)
        end
        return actor
    end
    local controller = valid{PlayerState = valid{PlayerId = 511}, ServerRequest_CreateActor = function(_, ...)
        local idNum, point, rotation, flagA, flagB, player, zeroA, zeroB, none, flagC = ...
        assert(select("#", ...) == 10 and flagA == false and flagB == true and flagC == false)
        assert(player == 511 and zeroA == 0 and zeroB == 0 and none:ToString() == "None")
        assert(point.Z == 123 and rotation.Pitch == 0 and rotation.Roll == 0)
        local def = assert(ids[idNum])
        local row = rows[def.characterRow]
        local tribe = f.expectedSpawnTribe or (f.manager.config.tribe_mode == "drone" and "Drone" or "NPC")
        assert(row.Tribe:ToString() == tribe)
        assert(row.ActorType == (tribe == "Monster" and f.originals[def.characterRow].actorType or (def.boss and 3 or 2)))
        f.requests[#f.requests + 1] = {time = f.ms, id = def.id, form = def.form, point = point, rotation = rotation,
            row = def.characterRow, characterId = idNum,
            tribe = row.Tribe:ToString(), actorType = row.ActorType,
            stats = {MaxHP = row.MaxHP, HPRegenPerSecond = row.HPRegenPerSecond, PhysicAttackPower = row.PhysicAttackPower}}
        if f.request then return f.request(def.id, point, rotation, def) end
        f:add(def.id == "guest" and def.characterRow or def.id, point, {form = def.form, tribe = tribe})
    end}
    local env = {FName = fname,
        StaticFindObject = function(path)
            assert(path ~= guestClass, "guest spawn uses the row ID without class resolution")
            if path == "/Script/NavigationSystem.Default__NavigationSystemV1" then return nav end
            if path == "/Game/Local/Data/CharacterTable.CharacterTable" then return tableObject end
            if path:find("/BehaviorTree/", 1, true) then
                f.treeLookups[#f.treeLookups + 1] = path
                return f.treeAssets[path]
            end
            assert(not path:find("CharacterStanceTable", 1, true), "legacy option must not resolve the shared speed table")
            assert(not path:find("CharacterTribeTable", 1, true), "spawn must not resolve the relation table")
            if path ~= roster.scarlet.classPath or f.dlc then return classes[path] end
        end,
        FindAllOf = function(className)
            f.scans[#f.scans + 1] = {className = className, time = f.ms}
            return assert(f.actors[className])
        end,
        NotifyOnNewObject = function(path, callback)
            assert((classes[path] or path == guestClass) and not f.notifications[path], "register each path once")
            f.notifications[path] = callback
        end,
    }
    f.env = env
    local fs = {
        read = function(path) assert(path == "Runtime/squad.json"); return f.saved end,
        writeAtomic = function(path, data)
            assert(path == "Runtime/squad.json")
            f.writes[#f.writes + 1] = assert(json.decode(data))
            f.saved = data
            return true
        end,
    }
    f.ctx = {pawn = pawn, controller = controller, worldKey = "100"}
    f.options = {root = "Runtime", session = "test-session", env = env, fs = fs,
        loop = {}, clock = function() return f.ms / 1000 end,
        log = {write = function(_, key, message, signature)
            f.logs[#f.logs + 1] = {key = key, message = message, signature = signature}
        end},
        config = {default_stance = "passive", restore_squad = true, sprint = true},
    }
    f.manager = Companions.new(f.options)
    function f:tick(ms, state)
        assert(ms >= self.ms)
        self.ms = ms
        self.manager:pump(self.ctx, state or "playable", function() return not self.blockWrite end)
    end
    function f:issue(command, args)
        local continuation = self.manager:command(command, args)
        assert(type(continuation) == "function" and continuation() == nil, "expected a deferred " .. command .. " receipt")
        return continuation
    end
    function f:rowIsRestored(id, form)
        local key = (guests[id] or roster.select(id, form)).characterRow
        local row, original = self.rows[key], self.originals[key]
        return row.Tribe:ToString() == original.tribe and row.ActorType == original.actorType
            and row.MaxHP == 1000 and row.HPRegenPerSecond == 5 and row.PhysicAttackPower == 150
    end
    return f
end

local function expect(ok, code, pass, why, message, data)
    assert(pass == ok and why == code, ("expected %s/%s, got %s/%s"):format(tostring(ok), code, tostring(pass), tostring(why)))
    assert(type(message) == "string" and type(data.messageZh) == "string")
    return data
end

do
    local f = fixture()
    f.nav = "try-next"
    local pos = {X = 1000, Y = 2000, Z = 40}
    local plot = f:add("raven", pos, {tribe = "Monster"})
    local other, spawned
    f.request = function(id, p)
        plot.pos = copy(p)
        spawned = f:add(id, copy(p, 10))
        other = f:add(id, copy(p, 45))
        other.Tags[1] = fname("Plot")
        f:add(id, copy(p, 501))
        f:add(id, copy(p, 0), {hidden = true})
    end
    f:tick(0)
    local receipt = f:issue("summon", {id = "raven"})
    expect(false, "busy", f.manager:command("recall", {id = "raven"}))
    f:tick(0)
    assert(#f.projections == 2 and #f.requests == 1 and #f.scans == 0)
    assert(not f:rowIsRestored("raven"), "keep CharacterTable overridden while native spawn is in flight")
    local request = f.requests[1]
    assert(request.id == "raven" and math.abs(request.rotation.Yaw - 30) < 0.0001)
    assert(math.abs(request.point.X - (1000 + 300 * math.cos(math.rad(210)))) < 0.0001)
    assert(math.abs(request.point.Y - (2000 + 300 * math.sin(math.rad(210)))) < 0.0001)
    assert(f.manager:status()[1].state == "spawning")
    f:tick(399)
    assert(#f.scans == 0 and receipt() == nil and not f:rowIsRestored("raven"))
    f.blockWrite = true
    f:tick(400)
    assert(#f.scans == 0 and f:rowIsRestored("raven"))
    assert(receipt() == nil and #f.writes == 0)
    assert(#plot.Tags == 0 and other.Tags[1]:ToString() == "Plot" and installs[#installs].actor == spawned)
    f.blockWrite = false
    f:tick(500)
    local data = expect(true, "ok", receipt())
    assert(spawned.Tags[1]:ToString() == "StellarCompanions:" .. data.uid)
    assert(f.writes[1].active.raven and #f.writes == 1)
    local status = f.manager:status()[1]
    assert(status.id == "raven" and status.uid == data.uid and status.stance == "passive" and not status.hidden)
    local timing
    for _, line in ipairs(f.logs) do
        if line.message:match("^Summon raven ok ") then timing = line.message end
    end
    assert(timing)
    for _, phase in ipairs({"class", "projection", "skills", "tribe_override", "request",
        "claim_notify", "tribe_restore", "tree"}) do
        assert(timing:find(phase .. "=", 1, true))
    end

    local already = f:issue("summon", {id = "raven"})
    f:tick(501)
    expect(false, "already_active", already())
    assert(#f.requests == 1 and #f.scans == 0)
    local stance = f:issue("set_stance", {id = "raven", stance = "assist"})
    f:tick(502)
    expect(true, "ok", stance())
    assert(f.writes[2].stance.raven == "assist" and installs[#installs].stance == "assist")
    local recall = f:issue("recall", {id = "raven"})
    f:tick(503)
    expect(true, "ok", recall())
    assert(#f.teleports == 1 and f.teleports[1].actor == spawned)
    local cooldown = f:issue("recall", {id = "raven"})
    f:tick(504)
    expect(false, "cooldown", cooldown())
    assert(#f.teleports == 1)
    local removal = f:issue("dismiss", {id = "raven"})
    f:tick(505)
    expect(true, "ok", removal())
    assert(#f.deaths == 1 and f.deaths[1].actor == spawned and f.deaths[1].stopped == "SC dismiss")
    assert(spawned.Tags[1]:ToString() == "None", "clear our ownership tag before pool return")
    assert(not f.writes[3].active.raven and f.writes[3].stance.raven == "assist")
    assert(#f.manager:status() == 0)
end

do
    local f = fixture()
    expect(false, "not_playable", f.manager:command("summon", {id = "raven"}))
    f.dlc = false
    f:tick(0)
    expect(false, "invalid_args", f.manager:command("summon", json.array()))
    expect(false, "invalid_id", f.manager:command("summon", {id = "unknown"}))
    expect(false, "invalid_stance", f.manager:command("set_stance", {id = "raven", stance = "unknown"}))
    local scarlet = f:issue("summon", {id = "scarlet"})
    f:tick(1)
    expect(false, "dlc_unavailable", scarlet())
    local features = f.manager:features()
    assert(features.companions[3].id == "scarlet" and features.companions[3].state == "unavailable")
    f.grounded = false
    local ground = f:issue("summon", {id = "raven"})
    f:tick(2)
    expect(false, "not_grounded", ground())
    f.grounded, f.nav = true, false
    local nav = f:issue("summon", {id = "raven"})
    f:tick(3)
    expect(false, "no_ground", nav())
    assert(#f.projections == 7 and #f.scans == 0 and #f.requests == 0, "three slots and four close points tried")
    local absent = f:issue("dismiss", {id = "raven"})
    f:tick(4)
    expect(false, "not_active", absent())
end

do
    local f = fixture()
    f.request = function() end
    f:tick(0)
    local receipt = f:issue("summon", {id = "tachy"})
    f:tick(0)
    f:tick(400)
    f:tick(1499)
    assert(#f.scans == 0 and not f:rowIsRestored("tachy"))
    f:tick(1500)
    assert(#f.scans == 1 and receipt() == nil)
    f:tick(2000)
    expect(false, "spawn_timeout", receipt())
    assert(#f.scans == 1 and f:rowIsRestored("tachy") and #f.writes == 0)
    f:tick(5000)
    assert(#f.requests == 1 and #f.scans == 1, "an uncertain request was replayed")
end

do
    local f = fixture()
    local actor = f:add("scarlet", {X = 0, Y = -100000, Z = 0})
    actor.Tags[1] = fname("StellarCompanions:previous-summon")
    local plot = f:add("scarlet", {X = 0, Y = 0, Z = 0}, {tribe = "Monster"})
    f.request = function(_, point)
        actor.pos = copy(point, 20)
        plot.pos = copy(point)
    end
    f:tick(0)
    local receipt = f:issue("summon", {id = "scarlet"})
    f:tick(0)
    f:tick(400)
    f:tick(1499)
    assert(#f.scans == 0 and receipt() == nil)
    f:tick(1500)
    f:tick(2000)
    expect(false, "spawn_timeout", receipt())
    assert(#f.scans == 1 and actor.Tags[1]:ToString() == "StellarCompanions:previous-summon")
    assert(#plot.Tags == 0)
end

do
    local f = fixture()
    local first = f:add("tachy", {X = 0, Y = 0, Z = 0})
    local second = f:add("tachy", {X = 0, Y = 0, Z = 0})
    f.request = function(_, point)
        first.pos, second.pos = copy(point), copy(point, 30)
    end
    f:tick(0)
    local receipt = f:issue("summon", {id = "tachy"})
    f:tick(0)
    f:tick(1500)
    f:tick(2000)
    expect(false, "spawn_timeout", receipt())
    assert(#f.scans == 1 and #first.Tags == 0 and #second.Tags == 0 and #f.deaths == 0)
end

for _, case in ipairs({
    {options = {treeError = "bad graph"}, detail = "bad graph"},
    {options = {tribe = "Monster"}, detail = "spawn_tribe_mismatch"},
    {options = {dropTag = true}},
}) do
    local f = fixture()
    f:tick(0)
    f.request = function(id, point) f:add(id, point, case.options) end
    local failed = f:issue("summon", {id = "raven"})
    f:tick(0)
    f:tick(400)
    local data = expect(false, "tree_failed", failed())
    assert(data.cleanup and (not case.detail or data.detail == case.detail))
    assert(f:rowIsRestored("raven") and #f.deaths == 1 and #f.writes == 0)
    assert(#f.manager:status() == 0)
end

do
    local f = fixture()
    f:tick(0)
    f.request = function() return false end
    local failed = f:issue("summon", {id = "raven"})
    f:tick(0)
    expect(false, "spawn_failed", failed())
    assert(f:rowIsRestored("raven") and #f.requests == 1)
    f.rows.M_Raven.ID = 42
    local tribe = f:issue("summon", {id = "raven"})
    f:tick(1)
    expect(false, "tribe_failed", tribe())
    assert(f:rowIsRestored("raven") and #f.requests == 1)
end

do
    local f = fixture()
    local options, actor = {rejectDestroy = true, treeError = "bad graph"}
    f:tick(0)
    f.request = function(id, point) actor = f:add(id, point, options) end
    local failed = f:issue("summon", {id = "raven"})
    f:tick(0)
    f:tick(400)
    assert(not expect(false, "tree_failed", failed()).cleanup)
    assert(actor.bHidden and actor.collision == false and f:rowIsRestored("raven"))
    local blocked = f:issue("summon", {id = "raven"})
    f:tick(800)
    expect(false, "busy", blocked())
    assert(#f.requests == 1 and #f.deaths == 0)
    f:tick(2399)
    options.rejectDestroy = false
    f:tick(2400)
    assert(#f.deaths == 1 and actor.Tags[1]:ToString() == "None" and #f.requests == 1)
end

do
    local f = fixture()
    f:tick(0)
    local paused = f:issue("summon", {id = "tachy"})
    f:tick(0)
    f:tick(400, "paused")
    f:tick(1500, "paused")
    assert(paused() == nil and #f.scans == 0 and #f.deaths == 0)
    f:tick(2000, "paused")
    expect(false, "spawn_timeout", paused())
    assert(#f.scans == 0 and f:rowIsRestored("tachy"))
    f:tick(3000, "paused")
    f:tick(3100)
    assert(#f.scans == 0 and #f.deaths == 1 and #f.requests == 1 and #f.writes == 0)
end

do
    local f = fixture()
    f:tick(0)
    local cancelled = f:issue("summon", {id = "tachy"})
    f:tick(0)
    f.ctx = {pawn = f.ctx.pawn, controller = f.ctx.controller, worldKey = "200"}
    f:tick(100)
    expect(false, "world_changed", cancelled())
    assert(f:rowIsRestored("tachy") and #f.requests == 1 and #f.scans == 0)
    assert(#f.writes == 0 and #f.manager:status() == 0)
end

do
    local f = fixture()
    f.env.noApprovedSkills = true
    local options = {rejectDestroy = true, badReadback = true}
    f.request = function(id, point) f:add(id, point, options) end
    f:tick(0)
    local summon = f:issue("summon", {id = "raven"})
    f:tick(0)
    f:tick(400)
    assert(expect(true, "passive_only", summon()).stance == "passive")
    local stance = f:issue("set_stance", {id = "raven", stance = "assist"})
    f:tick(401)
    expect(false, "passive_only", stance())
    local recall = f:issue("recall", {id = "raven"})
    f:tick(402)
    expect(false, "teleport_failed", recall())
    local cooldown = f:issue("recall", {id = "raven"})
    f:tick(403)
    expect(false, "cooldown", cooldown())
    local dismiss = f:issue("dismiss", {id = "raven"})
    f:tick(404)
    expect(false, "dismiss_failed", dismiss())
    assert(f.writes[#f.writes].active.raven)
end

local function runBatch(f, name)
    local batch = f:issue(name, {})
    for now = f.ms, f.ms + 2500, 25 do
        f:tick(now)
        if batch() ~= nil then return expect(true, "ok", batch()) end
    end
    error("batch did not finish: " .. name)
end

local function assertSpacing(steps, minimum)
    assert(#steps == #roster.order)
    for i, id in ipairs(roster.order) do
        assert(steps[i].id == id)
        if i > 1 then assert(steps[i].time - steps[i - 1].time >= minimum) end
    end
end

do
    local f = fixture()
    f:tick(0)
    assert(#runBatch(f, "summon_all").results == 3)
    assertSpacing(f.requests, 700)
    for _, id in ipairs(roster.order) do assert(f:rowIsRestored(id) and f.writes[#f.writes].active[id]) end
    assert(#runBatch(f, "recall_all").results == 3)
    assertSpacing(f.teleports, 300)
    assert(#runBatch(f, "dismiss_all").results == 3)
    assertSpacing(f.deaths, 300)
    assert(next(f.writes[#f.writes].active) == nil)
end

do
    local f = fixture()
    f.manager:configure(Config.parse('{"default_stance":"passive","companions":{"tachy":{"form":"infected"}}}'))
    f:tick(0)
    expect(false, "invalid_form", f.manager:command("summon", {id = "tachy", form = "beast"}))
    local receipt = f:issue("summon", {id = "tachy"})
    f:tick(0)
    assert(f.requests[1].form == "infected" and not f:rowIsRestored("tachy", "infected"))
    f:tick(400)
    assert(expect(true, "ok", receipt()).expectedActorType == 3)
    assert(f:rowIsRestored("tachy", "infected") and #installs[#installs].skills > 0)
    local status = f.manager:status()[1]
    assert(status.form == "infected" and #status.forms == 2 and status.forms[2].experimental)
    local blocked = f:issue("summon", {id = "tachy", form = "human"})
    f:tick(401)
    expect(false, "already_active", blocked())
    local remove = f:issue("dismiss", {id = "tachy"})
    f:tick(402)
    expect(true, "ok", remove())
    local explicit = f:issue("summon", {id = "tachy", form = "human"})
    f:tick(403)
    f:tick(900)
    assert(expect(true, "ok", explicit()).form == "human")
    assert(f.writes[#f.writes].form.tachy == "human" and #f.requests == 2)
end

do
    local f = fixture()
    f.manager:configure(Config.parse([[{"default_stance":"passive","tribe_mode":"attackable","boss_speed_override":true,
        "companions":{"tachy":{"scaling":{"daily":{"damage":140,"taken":80}}},
                      "raven":{"survival":{"regen":false}}}}]]))
    f:tick(0)
    local tachy = f:issue("summon", {id = "tachy"})
    f:tick(0)
    local tachyRow = f.requests[1].stats
    assert(tachyRow.MaxHP == 1250 and tachyRow.HPRegenPerSecond == 25 and tachyRow.PhysicAttackPower == 210)
    f:tick(400)
    assert(expect(true, "ok", tachy()).tribeMode == "npc" and f:rowIsRestored("tachy"))
    local features = f.manager:features()
    assert(features.tribe_mode == "npc" and features.tribe_relations_active == nil)
    assert(features.survival.revive and features.survival.revive_delay
        and features.survival.regen and features.survival.regen_rate
        and features.scaling.daily and not features.scaling.boss)
    local raven = f:issue("summon", {id = "raven"})
    f:tick(401)
    assert(f.rows.M_Raven.HPRegenPerSecond == 5, "regen off keeps the row's own regen")
    f:tick(900)
    expect(true, "ok", raven())
    local actor = f.manager.entries.raven.actor
    assert(actor.CharacterMovement.MaxRunSpeedOverride == 560)
    assert(f.stance.M_Raven.RunSpeed == 150 and f.stance.M_Raven.JoggingRunSpeed == 175
        and f.stance.M_Raven.WalkSpeed == 90)
    local first = f:issue("dismiss", {id = "tachy"})
    f:tick(901)
    expect(true, "ok", first())
    expect(true, "ok", f.manager:command("prepare_unload", {}))
    assert(actor.CharacterMovement.MaxRunSpeedOverride == 150)
    assert(f.manager:features().preparedForUnload and #f.manager:status() == 0)
    expect(false, "suspended", f.manager:command("summon", {id = "raven"}))
    f:tick(4000)
    assert(#f.requests == 2)
end

do
    local f = fixture()
    f.manager:configure(Config.parse('{"default_stance":"passive","tribe_mode":"attackable","boss_speed_override":true}'))
    f:tick(0)
    local first = f:issue("summon", {id = "raven"})
    f:tick(0)
    f:tick(400)
    expect(true, "ok", first())
    local actor = f.manager.entries.raven.actor
    local handoff = f.manager:handoff()
    assert(handoff.actors.raven.tribeMode == "npc" and handoff.actors.raven.form == "human")
    assert(actor.CharacterMovement.MaxRunSpeedOverride == 150)
end

do
    local f = fixture()
    f.manager:configure(Config.parse('{"default_stance":"passive","tribe_mode":"attackable","boss_speed_override":true}'))
    f:tick(0)
    local first = f:issue("summon", {id = "raven"})
    f:tick(0)
    f:tick(400)
    expect(true, "ok", first())
    local actor = f.manager.entries.raven.actor
    f.manager:configure(Config.parse(
        '{"default_stance":"passive","tribe_mode":"drone","boss_speed_override":true,"boss_speed":620}'))
    f:tick(750)
    assert(not actor:IsValid() and actor.CharacterMovement.MaxRunSpeedOverride == 150)
    f:tick(1151)
    local newActor = assert(f.manager.entries.raven.actor)
    assert(newActor ~= actor and newActor.CharacterMovement.MaxRunSpeedOverride == 560)
    local features, status = f.manager:features(), f.manager:status()[1]
    assert(features.tribe_mode == "drone" and status.tribe_mode == "drone"
        and features.boss_speed_override == nil)
    f.ctx.worldKey = "200"
    f:tick(1200)
    assert(newActor.CharacterMovement.MaxRunSpeedOverride == 150)
end

do
    local f = fixture()
    f:tick(0)
    local summon = f:issue("summon", {id = "raven"})
    f:tick(0)
    f:tick(400)
    expect(true, "ok", summon())
    local actor = f.manager.entries.raven.actor
    local movement = actor.CharacterMovement
    movement.destroyed = true
    local dismiss = f:issue("dismiss", {id = "raven"})
    f:tick(500)
    expect(false, "speed_failed", dismiss())
    assert(actor:IsValid() and f.manager.entries.raven.actor == actor)
    movement.destroyed = false
    dismiss = f:issue("dismiss", {id = "raven"})
    f:tick(600)
    expect(true, "ok", dismiss())
    assert(not actor:IsValid() and movement.MaxRunSpeedOverride == 150)
end

do
    local f = fixture()
    f:tick(0)
    local summon = f:issue("summon", {id = "raven"})
    f:tick(0)
    f:tick(400)
    expect(true, "ok", summon())
    local actor = f.manager.entries.raven.actor
    local movement = actor.CharacterMovement
    movement.destroyed = true
    expect(false, "dismiss_failed", f.manager:command("prepare_unload", {}))
    f:tick(3000)
    assert(actor:IsValid() and f.manager:features().speed_restore_pending)
    movement.destroyed = false
    f:tick(5000)
    assert(actor:IsValid() and movement.MaxRunSpeedOverride == 150)
    f:tick(7000)
    assert(not actor:IsValid())
    expect(true, "ok", f.manager:command("prepare_unload", {}))
end

do
    local f = fixture()
    f.manager:configure(Config.parse('{"tribe_mode":"drone"}'))
    f:tick(0)
    for _, row in ipairs({"M_Unlisted", "N_Dummy", "M_Raven", "n_adam", 30140}) do
        expect(false, "invalid_row", f.manager:command("summon_guest", {row = row}))
    end
    expect(false, "invalid_args", f.manager:command("summon_guest", {row = "N_Adam", id = "tachy"}))
    expect(false, "invalid_args", f.manager:command("dismiss_guest", {id = "guest_9"}))
    expect(false, "invalid_args", f.manager:command("dismiss_guest", {id = "guest", row = "N_Adam"}))
    expect(false, "invalid_row", f.manager:command("dismiss_guest", {row = "M_Unlisted"}))
    assert(#f.requests == 0)

    local older, selected, outside, invalid
    local options = {}
    f.request = function(_, point)
        older = f:add("M_Mann", point)
        older.Tags[1] = fname("OriginalStory")
        selected = f:add("M_Mann", copy(point, 300), options)
        outside = f:add("M_Mann", copy(point, 501))
        invalid = f:add("M_Mann", point)
        invalid.destroyed = true
    end
    local summon = f:issue("summon_guest", {row = "M_Mann"})
    f:tick(0)
    local squad, _, guest = f.manager:status()
    assert(#squad == 0 and guest.row == "M_Mann" and guest.state == "spawning")
    local request = f.requests[1]
    assert(request.characterId == 59010 and f.notifications[guestClass])
    assert(math.abs(request.point.X - (1000 + 400 * math.cos(math.rad(140)))) < 0.001)
    assert(math.abs(request.point.Y - (2000 + 400 * math.sin(math.rad(140)))) < 0.001)
    assert(request.tribe == "Drone" and request.actorType == 3 and not f:rowIsRestored("M_Mann"))
    assert(f.rows.M_Mann.MaxHP == 1000 and f.rows.M_Mann.HPRegenPerSecond == 5)
    f:tick(400)
    assert(expect(true, "ok", summon()).row == "M_Mann")
    assert(f:rowIsRestored("M_Mann") and #f.scans == 0 and #f.writes == 0 and not f.manager.active.guest)
    local installed = installs[#installs]
    assert(installed.actor == selected and installed.stance == "passive" and #installed.skills == 0)
    assert(older.Tags[1]:ToString() == "OriginalStory" and #outside.Tags == 0 and #invalid.Tags == 0)
    assert(selected.CharacterMovement.MaxRunSpeedOverride == 150)

    local moves, moveStatus = 0, 0
    local controller = valid{
        GetMoveStatus = function() return moveStatus end,
        MoveToActor = function(_, goal, radius)
            assert(goal == f.ctx.pawn and radius == 400)
            moves, moveStatus = moves + 1, 3
            return 2
        end,
        StopMovement = function() moveStatus = 0 end,
    }
    selected.GetController = function() return controller end
    selected.IsRunningSkill = function() error("guest skills must not be queried") end
    f.ctx.pawn.IsBattle = function() return true end
    selected.pos = {X = 1600, Y = 2000, Z = 40}
    f:tick(650)
    squad, _, guest = f.manager:status()
    assert(#squad == 0 and guest.distance == 600 and guest.state == "following" and moves == 1)
    selected.pos.X = 2500
    f:tick(1000)
    f:tick(5000)
    assert(moves == 1 and #f.teleports == 1 and f.teleports[1].actor == selected)
    selected.pos.X = 5000
    f:tick(5250)
    assert(#f.teleports == 2 and f.teleports[2].actor == selected)
    assert(selected.CharacterMovement.MaxRunSpeedOverride == 150)

    -- Summoning another Codex ally keeps the existing guest active in its own slot (up to 6 allies).
    local adam
    f.request = function(_, point)
        assert(selected:IsValid(), "coexisting Codex allies must not dismiss the previous guest")
        adam = f:add("N_Adam", point)
    end
    local secondGuest = f:issue("summon_guest", {row = "N_Adam"})
    f:tick(5252)
    f:tick(5653)
    assert(expect(true, "ok", secondGuest()).row == "N_Adam" and f:rowIsRestored("N_Adam"))
    assert(f.manager.entries.guest.actor == selected and f.manager.entries.guest_2.actor == adam)
    local _, _, primaryGuest, _, allGuests = f.manager:status()
    assert(primaryGuest.row == "M_Mann" and #allGuests == 2 and allGuests[2].id == "guest_2" and allGuests[2].row == "N_Adam")
    local dismissSecond = f:issue("dismiss_guest", {row = "N_Adam"})
    f:tick(5654)
    expect(true, "ok", dismissSecond())
    assert(selected:IsValid() and not adam:IsValid() and not f.manager.entries.guest_2)
    local dismiss = f:issue("dismiss_guest", {})
    f:tick(5655)
    expect(true, "ok", dismiss())
    squad, _, guest = f.manager:status()
    assert(#squad == 0 and guest == nil and not selected:IsValid() and #f.writes == 0)
end

do
    local f = fixture()
    f:tick(0)
    local unobserved
    f.request = function(_, point)
        unobserved = f:add("N_Adam", point, {suppressNotification = true})
    end
    local summon = f:issue("summon_guest", {row = "N_Adam"})
    f:tick(0)
    f:tick(1700)
    f:tick(2001)
    assert(summon() == nil, "guests wait longer than the fixed companions")
    f:tick(8001)
    expect(false, "spawn_timeout", summon())
    assert(#f.scans == 0 and #unobserved.Tags == 0 and f:rowIsRestored("N_Adam"))
    assert(not f.manager.entries.guest and not f.manager.active.guest)

    local otherFaction
    f.request = function(_, point)
        otherFaction = f:add("N_Adam", point, {tribe = "TribeNoCheck"})
    end
    summon = f:issue("summon_guest", {row = "N_Adam"})
    f:tick(8002)
    f:tick(8403)
    assert(summon() == nil, "a candidate without our tribe is skipped while waiting")
    f:tick(16500)
    expect(false, "spawn_timeout", summon())
    assert(otherFaction:IsValid() and #otherFaction.Tags == 0 and f:rowIsRestored("N_Adam"))

    f.request = nil
    summon = f:issue("summon_guest", {row = "N_Adam"})
    f:tick(16501)
    f:tick(16902)
    expect(true, "ok", summon())
    local guest = f.manager.entries.guest.actor
    f.ctx.worldKey = "200"
    f:tick(16903)
    f:tick(19100)
    assert(not guest:IsValid() and not f.manager.entries.guest and not f.manager.active.guest)
    assert(#f.requests == 3 and #f.scans == 0 and #f.writes == 0)
end

do
    local f = fixture()
    f:tick(0)
    local summon = f:issue("summon_guest", {row = "N_Adam"})
    f:tick(0)
    f:tick(400)
    expect(true, "ok", summon())
    local callback = f.notifications[guestClass]
    local actor = f.manager.entries.guest.actor
    f.options.handoff = f.manager:handoff()
    assert(actor:IsValid(), "reload teardown must run in the pump")
    f.options.session = "after-reload"
    f.manager = Companions.new(f.options)
    f:tick(500)
    assert(not actor:IsValid() and not f.manager.entries.guest)

    summon = f:issue("summon_guest", {row = "N_Adam"})
    f:tick(501)
    f:tick(902)
    expect(true, "ok", summon())
    assert(f.notifications[guestClass] == callback and #f.requests == 2 and #f.scans == 0)
end

do
    local f = fixture()
    local path = "/Game/GameDesign/Combat/BehaviorTree/Monster/M_Mann_AI"
    local objectPath = path .. ".M_Mann_AI"
    local asset = valid{}
    f.rows.M_Mann.BehaviorTreeRes = fname(path)
    f.treeAssets[objectPath] = asset
    local battleHook, dropped
    f.ctx.pawn.GetAddress = function() return 11 end
    f.env.RegisterHook = function(hookPath, callback)
        assert(hookPath == "/Script/SB.SBCharacter:Event_ChangeBattleState")
        battleHook = callback
        return 1, 2
    end
    f.options.loop.trackHook = function(_, hookPath, pre, post)
        assert(type(hookPath) == "string" and pre == 1 and post == 2)
        return "tracked"
    end
    f.options.loop.dropHook = function(_, handle)
        assert(handle == "tracked")
        dropped = true
        return true
    end
    local function battle(value)
        battleHook({get = function() return f.ctx.pawn end}, {get = function() return value end})
    end
    f:tick(0)
    for _, args in ipairs({{}, {fight = "true"}, {fight = 1}, {fight = json.null}, {fight = true, row = "M_Mann"}}) do
        expect(false, "invalid_args", f.manager:command("set_guest_combat", args))
    end
    local toggle = f:issue("set_guest_combat", {fight = true})
    f:tick(1)
    expect(false, "not_active", toggle())

    local summon = f:issue("summon_guest", {row = "M_Mann"})
    f:tick(2)
    f:tick(420)
    expect(true, "ok", summon())
    local _, events, status = f.manager:status()
    local guest = f.manager.entries.guest
    assert(#events == 0 and status.canFight and status.fight and status.combatReason == nil)
    assert(guest.installed == "passive" and f.treeLookups[1] == objectPath and #f.treeLookups == 1)

    assert(battleHook and not dropped)
    battle(true)
    f:tick(700)
    assert(guest.installed == "native" and installs[#installs].asset == asset)
    local started = #installs
    f:tick(900)
    assert(#installs == started)

    guest.actor.IsRunningSkill = function() return true end
    guest.actor.pos = {X = 3900, Y = 2000, Z = 40}
    f:tick(3330)
    assert(guest.installed == "native" and not guest.follow:isRegrouping())
    guest.actor.IsRunningSkill = function() return false end
    f:tick(3600)
    assert(guest.follow:isRegrouping() and guest.installed == "passive")
    toggle = f:issue("set_guest_combat", {fight = false})
    f:tick(3601)
    assert(expect(true, "ok", toggle()).fight == false and dropped)
    toggle = f:issue("set_guest_combat", {fight = true})
    f:tick(3602)
    assert(expect(true, "ok", toggle()).fight and guest.installed == "passive")
    f.ctx.pawn.IsBattle = function() return true end
    guest.actor.pos.X = 1450
    f:tick(3900)
    assert(guest.follow:isRegrouping() and guest.installed == "passive")
    f:tick(9601)
    assert(not guest.follow:isRegrouping() and guest.installed == "native")

    toggle = f:issue("set_guest_combat", {fight = false})
    f:tick(9602)
    assert(expect(true, "ok", toggle()).fight == false and guest.installed == "passive")
    _, events, status = f.manager:status()
    assert(events == nil and status.canFight and not status.fight)
    toggle = f:issue("set_guest_combat", {fight = true})
    f:tick(9603)
    expect(true, "ok", toggle())
    assert(guest.installed == "passive")
    f:tick(9852)
    assert(guest.installed == "native")
    guest.actor.pos.X = 5000
    f.nav = false
    f:tick(10103)
    assert(guest.installed == "passive" and #f.teleports == 0)
    toggle = f:issue("set_guest_combat", {fight = false})
    f:tick(10104)
    expect(true, "ok", toggle())
    toggle = f:issue("set_guest_combat", {fight = true})
    f:tick(10105)
    expect(true, "ok", toggle())
    f:tick(10354)
    assert(guest.installed == "passive" and #f.teleports == 0)
    f.nav = true
    f:tick(11105)
    assert(guest.installed == "passive" and #f.teleports == 1)
    f:tick(11356)
    assert(guest.installed == "native")
    local stopped
    guest.actor.BrainComponent.StopLogic = function(_, reason) stopped = reason end
    guest.actor.treeError = "passive rejected"
    f.ctx.pawn.IsBattle = function() return false end
    f:tick(11607)
    assert(guest.installed == nil and stopped == "SC passive tree failed")
    guest.actor.treeError = nil
    f:tick(13608)
    assert(guest.installed == "passive" and #f.treeLookups == 1 and #f.writes == 0)
end

do
    local path = "/Game/GameDesign/Combat/BehaviorTree/Monster/M_Mann_AI"
    for _, scenario in ipairs({"npc", "missing", "invalid", "run_failure"}) do
        local f = fixture()
        local isNpc = scenario == "npc"
        local row = isNpc and "N_Adam" or "M_Mann"
        f.rows.M_Mann.BehaviorTreeRes = path
        if scenario == "invalid" or scenario == "run_failure" then
            f.treeAssets[path .. ".M_Mann_AI"] = valid{destroyed = scenario == "invalid"}
        end
        f.request = function(_, point)
            local actor = f:add(row, point)
            if scenario == "run_failure" then actor.nativeTreeError = "native rejected" end
        end
        f.ctx.pawn.IsBattle = function() return true end
        f:tick(0)
        local summon = f:issue("summon_guest", {row = row})
        f:tick(0)
        f:tick(400)
        expect(true, "ok", summon())
        local _, _, status = f.manager:status()
        assert(not status.canFight and not status.fight)
        assert(status.combatReason == (isNpc and "no_monster_tree" or "tree_unavailable"))
        assert(f.manager.entries.guest.installed == "passive")
        local toggle = f:issue("set_guest_combat", {fight = true})
        f:tick(650)
        expect(false, "guest_follow_only", toggle())
        assert(f.manager.entries.guest.installed == "passive" and #f.treeLookups == (isNpc and 0 or 1))
    end
end

local function logged(f, pattern)
    local count, signatures = 0, {}
    for _, line in ipairs(f.logs) do
        if line.message:find(pattern) then
            count = count + 1
            signatures[count] = line.signature or false
        end
    end
    return count, signatures
end

do
    -- A companion created after its summon timed out is retired; the watch does not block commands.
    local f = fixture()
    local point
    f.request = function(_, requested) point = requested end
    f:tick(0)
    local receipt = f:issue("summon", {id = "raven"})
    f:tick(0)
    f:tick(2000)
    expect(false, "spawn_timeout", receipt())
    assert(f:rowIsRestored("raven") and #f.deaths == 0 and #f.manager.lateSpawns == 1)
    f.request = nil
    local tachy = f:issue("summon", {id = "tachy"})
    f:tick(2100)
    f:tick(2600)
    expect(true, "ok", tachy())
    local unrelated = f:add("raven", copy(point, 200))
    local story = f:add("raven", point)
    story.Tags[1] = fname("Plot")
    local late = f:add("raven", copy(point, 20), {tribe = "Monster"})
    f:tick(3000)
    assert(unrelated:IsValid() and story:IsValid())
    assert(not late:IsValid() and #f.deaths == 1 and f.deaths[1].stopped == "SC late arrival")
    assert(#late.Tags == 0 and not f.manager.entries.raven and #f.manager.lateSpawns == 0)
    assert(logged(f, "^raven arrived after its summon timed out; removed$") == 1)
    assert(f.manager.entries.tachy.actor:IsValid() and #f.requests == 2)
    local again = f:add("raven", point)
    f:tick(3100)
    assert(again:IsValid() and #f.deaths == 1, "one arrival is retired per timed-out summon")
end

do
    -- The watch ends after ten seconds or on a map change, and unload waits for it.
    local f = fixture()
    local point
    f.request = function(_, requested) point = requested end
    f:tick(0)
    local first = f:issue("summon", {id = "raven"})
    f:tick(0)
    f:tick(2000)
    expect(false, "spawn_timeout", first())
    expect(false, "busy", f.manager:command("prepare_unload", {}))
    f:tick(11999)
    assert(#f.manager.lateSpawns == 1)
    f:tick(12000)
    assert(#f.manager.lateSpawns == 0)
    local late = f:add("raven", point)
    f:tick(12100)
    assert(late:IsValid() and #f.deaths == 0, "an arrival after the window is left to the game")

    local second = f:issue("summon", {id = "raven"})
    f:tick(12101)
    f:tick(14101)
    expect(false, "spawn_timeout", second())
    assert(#f.manager.lateSpawns == 1)
    f.ctx = {pawn = f.ctx.pawn, controller = f.ctx.controller, worldKey = "200"}
    f:tick(14200)
    assert(#f.manager.lateSpawns == 0, "a map change ends the watch")
    expect(true, "ok", f.manager:command("prepare_unload", {}))
end

do
    -- A newer summon of the same form owns later creation notices; the older watch leaves it alone.
    local f = fixture()
    f.request = function() end
    f:tick(0)
    local first = f:issue("summon", {id = "raven"})
    f:tick(0)
    f:tick(2000)
    expect(false, "spawn_timeout", first())
    f.request = nil
    local second = f:issue("summon", {id = "raven"})
    f:tick(2100)
    f:tick(2600)
    expect(true, "ok", second())
    local companion = f.manager.entries.raven.actor
    f:tick(3000)
    f:tick(12100)
    assert(companion:IsValid() and f.manager.entries.raven.actor == companion and #f.deaths == 0)
    assert(#f.manager.lateSpawns == 0)
end

do
    -- A save that cannot complete delays a receipt by at most two seconds.
    local f = fixture()
    f:tick(0)
    f.blockWrite = true
    local receipt = f:issue("summon", {id = "raven"})
    f:tick(0)
    f:tick(400)
    assert(receipt() == nil and f.manager.dirty)
    f:tick(2390)
    assert(receipt() == nil)
    f:tick(2401)
    expect(true, "ok", receipt())
    assert(#f.writes == 0 and f.manager.dirty)
    local recall = f:issue("recall", {id = "raven"})
    f:tick(2402)
    assert(recall() == nil, "later commands still run while the save is pending")
    f.blockWrite = false
    f:tick(2500)
    expect(true, "ok", recall())
    assert(#f.writes == 1 and f.writes[1].active.raven and not f.manager.dirty)
end

do
    -- Every tree install is timed; installs at the pump budget are always logged.
    local f = fixture()
    f:tick(0)
    local summon = f:issue("summon", {id = "raven"})
    f:tick(0)
    f:tick(400)
    expect(true, "ok", summon())
    assert(logged(f, "^raven tree installed %(passive, 0%.00 ms%)$") == 1)
    local actor = f.manager.entries.raven.actor
    for _, stance in ipairs({"assist", "assist"}) do
        local ack = f:issue("set_stance", {id = "raven", stance = stance})
        f:tick(f.ms + 1)
        expect(true, "ok", ack())
    end
    local count, signatures = logged(f, "^raven tree installed %(assist, 0%.00 ms%)$")
    assert(count == 2 and signatures[1] == "installed:assist" and signatures[2] == signatures[1],
        "fast repeats of one mode share a log signature")
    actor.onInstall = function() f.ms = f.ms + 5 end
    for _ = 1, 2 do
        local ack = f:issue("set_stance", {id = "raven", stance = "passive"})
        f:tick(f.ms + 1)
        expect(true, "ok", ack())
    end
    count, signatures = logged(f, "^raven tree installed %(passive, 5%.00 ms%)$")
    assert(count == 2 and signatures[1] == false and signatures[2] == false,
        "slow installs bypass the shared signature")
    actor.onInstall, actor.treeError = nil, "bad graph"
    local failed = f:issue("set_stance", {id = "raven", stance = "assist"})
    f:tick(f.ms + 1)
    expect(false, "tree_failed", failed())
    assert(logged(f, "^raven tree failed %(assist, 0%.00 ms%): bad graph$") == 1)
end


-- Same class, same location and same tribe are not proof when BroadcastSpawnInfo
-- or stance aliases identify a different character row.
do
    local f, foreignId, foreignStance = fixture()
    f.request = function(_, point)
        foreignId = f:add("N_Adam", point)
        foreignStance = f:add("M_Mann", point, {characterId = 0, stance = "Adam_Idle"})
    end
    f:tick(0)
    local response = f:issue("summon_guest", {row = "M_Mann"})
    f:tick(0)
    f:tick(8000)
    expect(false, "spawn_timeout", response())
    assert(foreignId:IsValid() and #foreignId.Tags == 0)
    assert(foreignStance:IsValid() and #foreignStance.Tags == 0 and #f.deaths == 0)
end

-- Story NPCs carrying foreign Actor.Tags (e.g. Prologue N_Tachy) are never claimed by scan,
-- and opposite-faction spawns after a friendly NPC timeout are ignored by late watch.
do
    local f = fixture()
    local original = f:add("tachy", {X = 0, Y = 0, Z = 0})
    original.Tags[1] = fname("N_Tachy")
    local point
    f.request = function(_, where) point = where; original.pos = copy(where) end
    f:tick(0)
    local request = f:issue("summon", {id = "tachy"})
    f:tick(0)
    f:tick(1500)
    f:tick(2000)
    expect(false, "spawn_timeout", request())
    local unrelated = f:add("tachy", point, {tribe = "Monster"})
    f:tick(2400)
    assert(original:IsValid() and original.Tags[1]:ToString() == "N_Tachy")
    assert(unrelated:IsValid() and #f.deaths == 0 and #f.scans == 1)
end

-- Conflict-safe table restore preserves concurrent third-party edits, and foreign tags
-- appearing on a recycled actor release our ownership instead of destroying it.
do
    local f = fixture()
    local private
    f.request = function(_, point)
        private = f:add("M_Mann", point)
        f.rows.M_Mann.Tribe = fname("StoryAllegiance")
        f.originals.M_Mann.tribe = "StoryAllegiance"
    end
    f:tick(0)
    local receipt = f:issue("summon_guest", {row = "M_Mann"})
    f:tick(0)
    f:tick(400)
    expect(true, "ok", receipt())
    assert(f.rows.M_Mann.Tribe:ToString() == "StoryAllegiance", "preserve third-party row edit")
    private.Tags[2] = fname("StoryTakeover")
    local dismiss = f:issue("dismiss_guest", {})
    f:tick(450)
    expect(false, "not_active", dismiss())
    assert(private:IsValid() and #f.deaths == 0)
end

-- Pool reuse via watcher.known claims a previously unmarked actor without FindAllOf scans,
-- and async skill audits upgrade an active companion from passive to assist without status flicker.
do
    local f = fixture()
    local def = roster.select("tachy")
    local passes = 0
    f.manager.skills.prepare = function()
        passes = passes + 1
        if passes >= 3 then return {def.skills[1]} end
    end
    f.manager:configure(Config.parse('{"default_stance":"assist"}'))
    f:tick(0)
    local first = f:issue("summon", {id = "tachy"})
    f:tick(0)
    f:tick(400)
    local data = expect(true, "ok", first())
    assert(data.stance == "assist" and data.auditPending == true)
    local status = f.manager:status()[1]
    assert(status.stance == "assist" and status.auditPending == true)
    local ally = f.manager.entries.tachy
    local pooled = ally.actor
    assert(ally.installed == "passive" and ally.auditPending)
    f:tick(425)
    f:tick(650)
    assert(ally.installed == "assist" and not ally.auditPending, "finish audit after the ally starts following")
    status = f.manager:status()[1]
    assert(status.stance == "assist" and status.auditPending == false)

    local dismiss = f:issue("dismiss", {id = "tachy"})
    f:tick(700)
    expect(true, "ok", dismiss())
    assert(pooled.destroyed and pooled.Tags[1]:ToString() == "None" and #f.scans == 0)

    -- Simulate engine character pool reactivating the exact same UObject without NotifyOnNewObject.
    pooled.destroyed, pooled.bHidden = false, true
    f.request = function(_, point)
        pooled.pos = copy(point)
        pooled.bHidden = false
    end
    local second = f:issue("summon", {id = "tachy"})
    f:tick(750)
    f:tick(1151)
    local reused = expect(true, "ok", second())
    assert(f.manager.entries.tachy.actor == pooled and #f.scans == 0)
    assert(pooled.Tags[1]:ToString() == "StellarCompanions:" .. reused.uid)
end

-- Built-in non-story CDO tags and SpawnShow stances do not prevent Raven/Scarlet claiming;
-- Codex enemy/wild summons preserve native AI without replacing the ally guest, and new commands work.
do
    local f = fixture()
    local ravenSpawn
    f.rows.M_Raven.DefaultStanceAlias = fname("Raven_Idle")
    f.request = function(id, point)
        ravenSpawn = f:add(id, point, {stance = "Raven_SpawnShow"})
        ravenSpawn.Tags[1] = fname("PhotoModeSubjectTag_Raven")
    end
    f:tick(0)
    local r = f:issue("summon", {id = "raven"})
    f:tick(0)
    f:tick(400)
    expect(true, "ok", r())
    assert(f.manager.entries.raven.actor == ravenSpawn)

    local cycle = f:issue("cycle_stance", {})
    f:tick(410)
    local cycled = expect(true, "ok", cycle())
    assert(cycled.stance == "retaliate" and f.manager.entries.raven.requested == "retaliate")

    local pass = f:issue("toggle_pass_through", {})
    f:tick(420)
    assert(expect(true, "ok", pass()).pass_through == false and f.manager.config.pass_through == false)

    expect(false, "codex_empty", f.manager:command("summon_last_codex", {}))
    local installsBefore = #installs
    f.expectedSpawnTribe = "Monster"
    local spawnedEnemy
    f.request = function(_, point)
        spawnedEnemy = f:add("M_Mann", point, {tribe = "Monster"})
    end
    local enemy = f:issue("summon_guest", {row = "M_Mann", role = "enemy"})
    f:tick(430)
    f:tick(850)
    local enemyData = expect(true, "ok", enemy())
    assert(enemyData.role == "enemy" and enemyData.count == 1 and #f.manager.worldSpawns == 1)
    assert(#installs == installsBefore, "enemy Codex spawns must keep their untouched native AI")

    f.expectedSpawnTribe = "TribeNoCheck"
    local spawnedWild
    f.request = function(_, point)
        spawnedWild = f:add("N_Adam", point, {tribe = "TribeNoCheck"})
    end
    local wild = f:issue("summon_guest", {row = "N_Adam", role = "wild"})
    f:tick(860)
    f:tick(1300)
    local wildData = expect(true, "ok", wild())
    assert(wildData.role == "wild" and wildData.count == 2 and #f.manager.worldSpawns == 2)
    assert(#installs == installsBefore, "wild Codex spawns must keep their untouched native AI")

    local repeatWild = f:issue("summon_last_codex", {})
    f:tick(1310)
    f:tick(1750)
    assert(expect(true, "ok", repeatWild()).count == 3 and #f.manager.worldSpawns == 3)

    local clear = f:issue("clear_codex", {})
    f:tick(1760)
    assert(expect(true, "ok", clear()).cleared == 3 and #f.manager.worldSpawns == 0)
    assert(spawnedEnemy.destroyed and spawnedWild.destroyed)
end

-- Supply Camp rests return dynamic pawns to the object pool (wiping Tags) during cinematic state;
-- standing up must automatically re-summon both Squad companions and Codex allies instead of dismissing them.
-- Also verify unit-own battle retaliation (when EVE is not fighting) and Boss native_ai BehaviorTree upgrade.
do
    local f = fixture()
    local ravenBtPath = "/Game/GameDesign/Combat/BehaviorTree/Monster/M_Raven_AI"
    local mannBtPath = "/Game/GameDesign/Combat/BehaviorTree/Monster/M_Mann_AI"
    local ravenAsset, mannAsset = valid{}, valid{}
    f.rows.M_Raven.BehaviorTreeRes = fname(ravenBtPath)
    f.rows.M_Mann.BehaviorTreeRes = fname(mannBtPath)
    f.treeAssets[ravenBtPath .. ".M_Raven_AI"] = ravenAsset
    f.treeAssets[mannBtPath .. ".M_Mann_AI"] = mannAsset

    local battleHook
    f.env.RegisterHook = function(_, callback)
        battleHook = callback
        return 11, 12
    end
    f.options.loop.trackHook = function() return "tracked" end
    f.options.loop.dropHook = function() return true end
    f.manager:configure(Config.parse('{"default_stance":"retaliate","disable_grabs":false}'))
    f:tick(0)
    local sumRaven = f:issue("summon", {id = "raven"})
    f:tick(10)
    f:tick(420)
    expect(true, "ok", sumRaven())
    local sumMann = f:issue("summon_guest", {row = "M_Mann"})
    f:tick(430)
    f:tick(860)
    expect(true, "ok", sumMann())

    local ravenActor = f.manager.entries.raven.actor
    local mannActor = f.manager.entries.guest.actor
    assert(f.manager.entries.raven.installed == "passive" and f.manager.entries.guest.installed == "passive")

    -- Monster hits Raven and Mann while EVE IsBattle() stays false: both immediately retaliate with vanilla Boss AI.
    assert(battleHook ~= nil)
    battleHook({get = function() return ravenActor end}, {get = function() return true end})
    battleHook({get = function() return mannActor end}, {get = function() return true end})
    f:tick(2600)
    assert(f.manager.entries.raven.installed == "native" and f.manager.entries.guest.installed == "native")

    -- Sitting at a Supply Camp enters cinematic state and resets pooled pawn Tags.
    f:tick(2900, "cinematic")
    assert(f.manager.entries.raven.state == "hidden" and f.manager.entries.guest.state == "hidden")
    rawset(ravenActor.Tags, 1, nil)
    rawset(mannActor.Tags, 1, nil)

    -- Standing up from the Camp: pooled actors are disowned cleanly (never destroyed) and both units auto-respawn.
    f:tick(3200)
    assert(not ravenActor.destroyed and not mannActor.destroyed)
    assert(f.manager.active.raven == true and f.manager.entries.raven.state == "lost")
    assert(f.manager.entries.guest ~= nil and f.manager.entries.guest.state == "lost")
    f:tick(5300)
    f:tick(5750)
    f:tick(6200)
    f:tick(6650)
    assert(f.manager.entries.raven.actor ~= nil and f.manager.entries.raven.actor ~= ravenActor)
    assert(f.manager.entries.guest.actor ~= nil and f.manager.entries.guest.actor ~= mannActor)
end

-- Scarlet bamboo hat toggle (CH_P_EVE_Hongryeon_01_02 + fur slots via ShowMaterialSection with SectionIndex = -1,
-- coat repair on Hongryeon_03, material-name fallback, live config toggle, pool restoration) and refresh_appearance.
do
    local f = fixture()
    local sectionCalls = {}
    local slotMap = {
        Hongryeon_01 = 0,
        Basebody = 1,
        Hongryeon_03 = 2,
        fur = 3,
        CH_P_EVE_Hongryeon_01_02 = 4,
        HR = 5,
    }
    local function attachScarletMesh(actor, useMaterialFallback)
        actor.Mesh = valid{
            GetNumLODs = function() return 3 end,
            GetMaterialIndex = function(_, slotFName)
                if useMaterialFallback then return -1 end
                return slotMap[slotFName:ToString()] or -1
            end,
            GetNumMaterials = function() return 6 end,
            GetMaterial = function(_, idx)
                local names = {
                    [0] = "MI_CH_M_NA_961_01",
                    [1] = "MI_CH_M_NA_961_Skin",
                    [2] = "MI_CH_M_NA_961_03",
                    [3] = "MI_CH_M_NA_961_Fur",
                    [4] = "MI_CH_M_NA_961_02",
                    [5] = "MI_CH_M_NA_961_Hair",
                }
                return valid{GetFName = function() return fname(names[idx]) end}
            end,
            ShowMaterialSection = function(_, matIdx, secIdx, show, lod)
                sectionCalls[#sectionCalls + 1] = {actor = actor, mat = matIdx, sec = secIdx, show = show, lod = lod}
            end,
        }
        local baseDestroy = actor.K2_DestroyActor
        actor.K2_DestroyActor = function(self)
            -- Before Scarlet returns to the engine character pool, any hidden hat sections must be restored.
            if #sectionCalls > 0 then
                local lastShow = {}
                for _, call in ipairs(sectionCalls) do
                    if call.actor == self then
                        lastShow[call.mat .. ":" .. call.lod] = call.show
                    end
                end
                for key, shown in pairs(lastShow) do
                    assert(shown == true, "Scarlet hat slot " .. key .. " must be restored before pool return")
                end
            end
            return baseDestroy(self)
        end
    end

    local scarletSpawnCount = 0
    f.request = function(id, point, _, def)
        if id == "scarlet" then
            scarletSpawnCount = scarletSpawnCount + 1
            local actor = f:add("scarlet", point, {form = def.form})
            attachScarletMesh(actor, scarletSpawnCount >= 2)
            return
        end
        f:add(def.id == "guest" and def.characterRow or def.id, point, {form = def.form})
    end

    -- Default hide_hat = false leaves external outfit/hat-replacer mods completely untouched (zero calls).
    f:tick(0)
    local sumScarlet = f:issue("summon", {id = "scarlet"})
    f:tick(10)
    f:tick(420)
    expect(true, "ok", sumScarlet())
    local firstScarlet = f.manager.entries.scarlet.actor
    assert(#sectionCalls == 0, "default hide_hat=false must not touch mesh sections")

    -- Live toggle hide_hat = true repairs Hongryeon_03 (2, show=true) and hides only CH_P_EVE_Hongryeon_01_02 (4) and fur (3).
    f.manager:configure(Config.parse('{"companions":{"scarlet":{"hide_hat":true}}}'))
    assert(#sectionCalls == 9)
    for i = 1, 3 do
        assert(sectionCalls[i].mat == 2 and sectionCalls[i].sec == -1 and sectionCalls[i].show == true)
    end
    for i = 4, 9 do
        local call = sectionCalls[i]
        assert((call.mat == 4 or call.mat == 3) and call.sec == -1 and call.show == false and call.lod >= 0 and call.lod <= 2)
    end

    -- Live toggle hide_hat = false immediately shows both hat slots again without re-touching Hongryeon_03.
    f.manager:configure(Config.parse('{"companions":{"scarlet":{"hide_hat":false}}}'))
    assert(#sectionCalls == 15)
    for i = 10, 15 do
        assert(sectionCalls[i].show == true and sectionCalls[i].sec == -1)
    end

    -- Turn hide_hat = true back on, place Scarlet on Hold, summon a friendly guest, and run refresh_appearance.
    f.manager:configure(Config.parse('{"companions":{"scarlet":{"hide_hat":true}}}'))
    local holdScarlet = f:issue("hold", {id = "scarlet"})
    f:tick(430)
    assert(expect(true, "ok", holdScarlet()).holding == true)

    local sumGuest = f:issue("summon_guest", {row = "N_Adam"})
    f:tick(440)
    f:tick(860)
    expect(true, "ok", sumGuest())
    local firstGuest = f.manager.entries.guest.actor

    -- Refresh Scarlet alone: old actor restores hat sections before pool return; new actor spawns via material-name fallback and preserves Hold + hide_hat.
    local refreshOne = f:issue("refresh_appearance", {id = "scarlet"})
    f:tick(870)
    f:tick(900)
    f:tick(1350)
    local refreshedOne = expect(true, "ok", refreshOne())
    assert(refreshedOne.refreshed == 1 and firstScarlet.destroyed)
    local secondScarlet = f.manager.entries.scarlet.actor
    assert(secondScarlet ~= nil and secondScarlet ~= firstScarlet and f.manager.entries.scarlet.holding == true)
    local secondCalls = 0
    for _, call in ipairs(sectionCalls) do
        if call.actor == secondScarlet and call.show == false then secondCalls = secondCalls + 1 end
    end
    assert(secondCalls == 6, "material-name fallback must hide both hat slots across all 3 LODs")

    -- Refresh all active allies (Scarlet + friendly Codex guest).
    local refreshAll = f:issue("refresh_appearance", {})
    for step = 1400, 2600, 100 do f:tick(step) end
    local refreshedAll = expect(true, "ok", refreshAll())
    assert(refreshedAll.refreshed == 2 and secondScarlet.destroyed and firstGuest.destroyed)
    assert(f.manager.entries.scarlet.actor ~= secondScarlet and f.manager.entries.scarlet.holding == true)
    assert(f.manager.entries.guest.actor ~= nil and f.manager.entries.guest.actor ~= firstGuest)

    -- If refresh_appearance fails mid-way (e.g. EVE jumps off ground right after dismissal),
    -- squad membership is preserved and auto-recovery re-summons Scarlet once grounded again.
    f.grounded = false
    local failedRefresh = f:issue("refresh_appearance", {id = "scarlet"})
    f:tick(2700)
    expect(false, "not_grounded", failedRefresh())
    assert(f.manager.active.scarlet == true and f.manager.entries.scarlet.state == "lost")
    f.grounded = true
    for step = 4800, 5600, 100 do f:tick(step) end
    assert(f.manager.entries.scarlet.actor ~= nil
        and (f.manager.entries.scarlet.state == "following" or f.manager.entries.scarlet.state == "idle"))
end

-- Target veto transitions directly from native to passive in one install (no native -> assist -> passive bounce),
-- and un-destroyable cleanup / dead movement speed restores expire after 5 retries so slots never stay busy forever.
do
    local f = fixture()
    local btPath = "/Game/GameDesign/Combat/BehaviorTree/Monster/M_Scarlet_AI"
    f.rows[roster.scarlet.characterRow].BehaviorTreeRes = fname(btPath)
    f.treeAssets[btPath .. ".M_Scarlet_AI"] = valid{}
    f.manager:configure(Config.parse('{"default_stance":"assist","disable_grabs":false}'))
    f:tick(0)
    local sum = f:issue("summon", {id = "scarlet"})
    f:tick(10)
    f:tick(420)
    expect(true, "ok", sum())
    local scarletEntry = f.manager.entries.scarlet
    local scarletActor = scarletEntry.actor
    local distantFoe = f:add("M_Mann", {X = 4500, Y = 2000, Z = 40}, {tribe = "Monster", suppressNotification = true})
    distantFoe.GetActorBottomLocation = function(self) return self.pos end
    scarletActor.GetActorBottomLocation = function(self) return self.pos end
    f.ctx.pawn.GetActorBottomLocation = function() return {X = 1000, Y = 2000, Z = 40} end
    scarletActor.GetController = function()
        return valid{GetMoveStatus = function() return 0 end, StopMovement = function() end, LineOfSightTo = function() return true end}
    end
    -- Engage at 15m first (installs native), then foe blinks to 35m (>30m battle leash): must install passive once, not assist then passive.
    distantFoe.pos = {X = 2500, Y = 2000, Z = 40}
    scarletActor.GetLockOnTargetCharacter = function() return distantFoe end
    f:tick(1000)
    assert(scarletEntry.installed == "native")
    local countBeforeVeto = #installs
    distantFoe.pos = {X = 4500, Y = 2000, Z = 40}
    f:tick(1600)
    assert(scarletEntry.installed == "passive" and #installs == countBeforeVeto + 1,
        "target veto must switch directly to passive without an intermediate assist install")
    f:tick(1900)
    f:tick(2800)
    assert(scarletEntry.installed == "passive" and #installs == countBeforeVeto + 1,
        "veto cooldown prevents immediate passive <-> assist thrashing on the same distant target")

    -- Bounded cleanup retries release a permanently un-destroyable actor after 5 attempts instead of staying busy forever.
    local f2 = fixture()
    f2:tick(0)
    f2.request = function(id, point) f2:add(id, point, {rejectDestroy = true, treeError = "bad graph"}) end
    local badSummon = f2:issue("summon", {id = "raven"})
    f2:tick(10)
    f2:tick(420)
    expect(false, "tree_failed", badSummon())
    assert(next(f2.manager.cleanup) ~= nil)
    for step = 2500, 11000, 2000 do f2:tick(step) end
    assert(next(f2.manager.cleanup) == nil, "cleanup must abandon un-destroyable actor after 5 retries")
    f2.request = nil
    local retryRaven = f2:issue("summon", {id = "raven"})
    f2:tick(11100)
    f2:tick(11600)
    expect(true, "ok", retryRaven())

    -- Solo Scarlet uses dynamic slot 0 (mid radius 300 instead of 440), ignores sticky Boss IsBattle() == true
    -- when no enemy is locked, and drops out of native Boss AI to follow immediately when EVE sprints away.
    local f3 = fixture()
    local evePos = {X = 1000, Y = 2000, Z = 40}
    local eveVel = {X = 0, Y = 0, Z = 0}
    f3.ctx.pawn.K2_GetActorLocation = function() return evePos end
    f3.ctx.pawn.GetVelocity = function() return eveVel end
    f3.rows[roster.scarlet.characterRow].BehaviorTreeRes = fname(btPath)
    f3.treeAssets[btPath .. ".M_Scarlet_AI"] = valid{}
    f3.manager:configure(Config.parse('{"default_stance":"retaliate"}'))
    f3:tick(0)
    local sumScarlet = f3:issue("summon", {id = "scarlet"})
    f3:tick(10)
    f3:tick(420)
    expect(true, "ok", sumScarlet())
    local scEntry = f3.manager.entries.scarlet
    local scActor = scEntry.actor
    local lastMoveRadius = nil
    local moveStatus = 0
    scActor.IsBattle = function() return true end -- Boss pawn spawns with sticky IsBattle() == true
    scActor.IsRunningSkill = function() return false end
    scActor.GetController = function()
        return valid{
            GetMoveStatus = function() return moveStatus end,
            MoveToActor = function(_, _, r) lastMoveRadius = r; moveStatus = 3; return 2 end,
            StopMovement = function() moveStatus = 0 end,
        }
    end
    -- Past the 1.5 s grace, sticky IsBattle() == true must NOT push Scarlet into native/fighting without an enemy.
    f3:tick(2200)
    assert(scEntry.installed == "passive" and scEntry.unitBattle == false)
    evePos = {X = 1450, Y = 2000, Z = 40} -- 450 cm away from spawn (~750 cm total, > 300 + 120)
    f3:tick(2500)
    assert(scEntry.followSlot == 0 and lastMoveRadius == 300 and scEntry.state == "following",
        "solo Scarlet must use slot 0 radius (300) and follow immediately")

    -- Summoning Tachy shifts Scarlet to slot 1 (radius 370); dismissing Tachy restores Scarlet to slot 0.
    local sumTachy = f3:issue("summon", {id = "tachy"})
    f3:tick(2550)
    f3:tick(3000)
    expect(true, "ok", sumTachy())
    f3:tick(3300)
    assert(f3.manager.entries.tachy.followSlot == 0 and scEntry.followSlot == 1)
    local disTachy = f3:issue("dismiss", {id = "tachy"})
    f3:tick(3350)
    expect(true, "ok", disTachy())
    f3:tick(3600)
    assert(scEntry.followSlot == 0)

    -- Default disable_grabs = true keeps Scarlet on her audited grab-free combat tree during battle
    -- so Boss grabs never freeze enemy Bosses; explicitly setting disable_grabs = false enables native Boss AI,
    -- and EVE sprinting away without an enemy still drops native AI and resumes MoveToActor immediately.
    moveStatus, lastMoveRadius = 0, nil
    f3.ctx.pawn.IsBattle = function() return true end
    scActor.pos = copy(evePos, -100)
    eveVel = {X = 0, Y = 0, Z = 0}
    f3:tick(3900)
    assert(scEntry.installed == "retaliate", "default disable_grabs=true must use audited grab-free SC_Tree in combat")
    f3.manager:configure(Config.parse('{"default_stance":"retaliate","disable_grabs":false}'))
    f3:tick(4200)
    assert(scEntry.installed == "native", "explicit disable_grabs=false enables vanilla Boss AI")
    evePos = {X = 2100, Y = 2000, Z = 40}
    eveVel = {X = 600, Y = 0, Z = 0}
    f3:tick(4500)
    assert(scEntry.installed ~= "native" and lastMoveRadius == 300 and scEntry.state == "following",
        "EVE sprinting away without an enemy must drop native AI and resume MoveToActor immediately")

    -- Controller summon_all hotkey with initially unloaded Squad Blueprints and LoadAsset present:
    -- never calls synchronous LoadAsset on character Blueprints, never hooks /Script/SB.SBCharacter,
    -- claims all 3 companions via game-thread scan, and reports dlc_unavailable when DLC never mounts.
    local f4 = fixture()
    local loadedClasses = {}
    local origFind = f4.env.StaticFindObject
    f4.env.LoadAsset = function(path)
        error("synchronous LoadAsset must not run during summon_all: " .. tostring(path))
    end
    f4.env.StaticFindObject = function(path)
        for _, id in ipairs(roster.order) do
            local def = roster.select(id)
            if path == def.classPath and not loadedClasses[path] then return nil end
        end
        return origFind(path)
    end
    f4.request = function(id, point)
        local def = roster.select(id)
        loadedClasses[def.classPath] = true
        f4:add(id, copy(point, 20), {suppressNotification = true})
    end
    f4:tick(0)
    f4.manager:queueKey("summon_all", {})
    for now = 0, 3200, 50 do f4:tick(now) end
    assert(not f4.notifications["/Script/SB.SBCharacter"], "must never register base SBCharacter hook for Squad spawns")
    local allStatus = f4.manager:status()
    assert(#allStatus == 3 and allStatus[1].id == "tachy" and allStatus[2].id == "raven" and allStatus[3].id == "scarlet")

    local f5 = fixture()
    f5.dlc = false
    f5.env.LoadAsset = function() error("must not LoadAsset missing DLC Blueprint") end
    f5.request = function() end
    f5:tick(0)
    local missScarlet = f5:issue("summon", {id = "scarlet"})
    f5:tick(0)
    f5:tick(2000)
    expect(false, "dlc_unavailable", missScarlet())
    assert(f5.manager:features().companions[3].state == "unavailable")

    -- Toggling "Enemies ignore companions" (tribe_mode = "drone") while companions are already
    -- active immediately reloads them in place as Drone with untargetable = true.
    local f6 = fixture()
    f6:tick(0)
    local sumR = f6:issue("summon", {id = "raven"})
    f6:tick(0)
    f6:tick(420)
    expect(true, "ok", sumR())
    assert(f6.manager.entries.raven.tribeMode == "npc" and installs[#installs].untargetable == false)
    local oldRaven = f6.manager.entries.raven.actor
    f6.manager:configure(Config.parse('{"tribe_mode":"drone"}'))
    for now = 450, 1200, 50 do f6:tick(now) end
    assert(not oldRaven:IsValid(), "previous NPC-tribe pawn must be dismissed")
    assert(f6.manager.entries.raven.tribeMode == "drone" and f6.manager.entries.raven.actor:IsValid())
    assert(f6.requests[#f6.requests].tribe == "Drone" and installs[#installs].untargetable == true)
    assert(f6.manager.entries.raven.actor.bDisableLockonTarget == true)

    -- Toggling reduce_impact live re-installs combat trees with updated reduceImpact flag.
    f6.manager:configure(Config.parse('{"tribe_mode":"drone","default_stance":"assist","reduce_impact":true}'))
    for now = 1250, 1400, 50 do f6:tick(now) end
    assert(installs[#installs].reduceImpact == true)
    f6.manager:configure(Config.parse('{"tribe_mode":"drone","default_stance":"assist","reduce_impact":false}'))
    for now = 1450, 1600, 50 do f6:tick(now) end
    assert(installs[#installs].reduceImpact == false)
end

print("companion commands ok")
