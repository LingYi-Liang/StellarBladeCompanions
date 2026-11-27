-- Companions.new{root, session, config, log, loop, env?, fs?, clock?, handoff?}.
-- :command(name, args) returns a bridge result or a continuation for a squad job.
-- :queueKey(name, args) queues an input edge; :pump(ctx, state, writeSlot)
-- advances transitions, at most one job step, late-arrival watches for timed-out
-- summons and any pending squad publication. A receipt waits at most two seconds
-- after its job for squad.json to be saved.
-- :status() returns changed companions, recent events when changed, and the guest if present.
-- :features() returns changed capabilities; :handoff() is for soft reload.
local Actor = require("sc_companion_actor")
local CodexRows = require("sc_codex_rows")
local Config = require("sc_config")
local Roster = require("sc_roster")
local Skills = require("sc_skills")
local SpawnTribe = require("sc_spawn_tribe")
local Follow = require("sc_follow")
local Tree = require("sc_tree")
local Fs = require("sc_fs")
local Json = require("sc_json")

local Companions = {}
Companions.__index = Companions

local BATTLE_HOOK = "/Script/SB.SBCharacter:Event_ChangeBattleState"
local TRAVEL_DISTANCE2 = 3000^2
local DOWN_DISTANCE2 = 50000^2
local SKILL_BATTLE_HOLD = 6
local MOVEMENT_HOLD = 1
local EVENT_LIMIT = 8
local BATCH = {summon_all = "summon", dismiss_all = "dismiss", recall_all = "recall"}
local EVENT_COMMAND = {summon = true, dismiss = true, recall = true, hold = true}
local STANCE = {passive = true, assist = true, retaliate = true}
local GUEST = "guest"
local GUEST_CLAIM_SECONDS = 8
local GUEST_ANGLE = 140
local GUEST_SETTINGS = {stance = "passive", follow = "far", regroup = true}
local GUEST_COMMAND = {summon_guest = "summon", dismiss_guest = "dismiss", set_guest_combat = "set_guest_combat"}
-- A timed-out summon keeps its creation notices open this long to retire a late arrival.
local LATE_WATCH_SECONDS = 10
-- A receipt waits at most this long for squad.json after its job finished.
local PERSIST_WAIT_SECONDS = 2
-- Automatic returns rescheduled after an unconfirmed summon, per companion, until one succeeds.
local AUTO_RETRY_LIMIT = 2
-- Tree installs at or above the pump budget are always logged with their duration.
local SLOW_INSTALL_MS = 4
local FOLLOW_SLOTS = {}
for index, id in ipairs(Roster.order) do FOLLOW_SLOTS[id] = index - 1 end
local TRIBE = SpawnTribe.tribes
Companions.commands = {"summon", "dismiss", "recall", "set_stance", "hold",
    "summon_all", "dismiss_all", "recall_all", "summon_guest", "dismiss_guest", "set_guest_combat",
    "reload_config", "prepare_unload", "ping", "status_now"}

local MESSAGES = {
    ok = {en = "Completed.", zh = "已完成。"},
    not_playable = {en = "Wait for normal gameplay.", zh = "请等待恢复正常游玩。"},
    not_grounded = {en = "Stand on the ground first.", zh = "请先站在地面上。"},
    dlc_unavailable = {en = "Scarlet's DLC is unavailable.", zh = "红莲所需的 DLC 不可用。"},
    no_ground = {en = "No navigable ground nearby.", zh = "附近没有可用的落点。"},
    spawn_timeout = {en = "The game did not confirm the summon.", zh = "游戏未确认召唤结果。"},
    spawn_failed = {en = "The game rejected the summon.", zh = "游戏拒绝了召唤。"},
    tribe_failed = {en = "Could not verify the companion's allegiance.", zh = "无法确认同伴的阵营。"},
    speed_failed = {en = "Could not verify the movement speed change.", zh = "无法确认移动速度变更。"},
    config_error = {en = "The configuration is invalid. Defaults are in use.", zh = "配置无效，已使用默认设置。"},
    already_active = {en = "This companion is already present.", zh = "这名同伴已在场。"},
    not_active = {en = "This companion is not present.", zh = "这名同伴不在场。"},
    tree_failed = {en = "Could not start the companion's behavior.", zh = "无法启动同伴行动。"},
    dismiss_failed = {en = "The game did not confirm the dismissal.", zh = "游戏未确认解散。"},
    teleport_failed = {en = "The game did not confirm the recall position.", zh = "游戏未确认召回落点。"},
    cooldown = {en = "Wait five seconds between recalls.", zh = "两次传送之间请间隔五秒。"},
    invalid_id = {en = "Unknown companion.", zh = "未知的同伴。"},
    invalid_row = {en = "Unknown Codex entry.", zh = "未知的图鉴角色。"},
    invalid_form = {en = "Unknown form for this companion.", zh = "这名同伴没有指定的形态。"},
    form_unavailable = {en = "The game could not load this form.", zh = "游戏未能加载此形态。"},
    invalid_stance = {en = "Unknown companion stance.", zh = "未知的同伴指令。"},
    invalid_args = {en = "Invalid command arguments.", zh = "命令参数无效。"},
    busy = {en = "A squad command is already running.", zh = "已有小队命令正在执行。"},
    suspended = {en = "The mod is prepared for unloading. Reload it to resume.",
        zh = "模组已进入卸载准备状态。重新加载后可继续使用。"},
    world_changed = {en = "The game changed maps.", zh = "游戏已切换地图。"},
    passive_only = {en = "No attack passed the safety audit. The companion will only follow.",
        zh = "没有通过安全审核的攻击招式。同伴只会跟随。"},
    guest_follow_only = {en = "This guest can only follow.", zh = "这名客串同伴只能跟随。"},
}

local FORM_OPTIONS = {}
for _, id in ipairs(Roster.order) do
    local options = Json.array()
    for _, def in ipairs(Roster[id].forms) do
        options[#options + 1] = {form = def.form, name = def.name, experimental = def.experimental,
            classUnconfirmed = def.classUnconfirmed, dlc = def.dlc}
    end
    FORM_OPTIONS[id] = options
end

function Companions.reply(ok, code, data)
    local message = MESSAGES[code]
    data = data or {}
    data.messageZh = message.zh
    return ok, code, message.en, data
end
local reply = Companions.reply

local function stateFromDisk(fs, path, log)
    local content = fs.read(path, 65536)
    local object = Json.decode(content)
    local active, stances, forms = {}, {}, {}
    if type(object) ~= "table" or object == Json.null then
        if content then log:write("squad_read", "Could not parse squad.json") end
        return active, stances, forms
    end
    local savedActive = type(object.active) == "table" and object.active or {}
    local savedStances = type(object.stance) == "table" and object.stance or {}
    local savedForms = type(object.form) == "table" and object.form or {}
    for _, id in ipairs(Roster.order) do
        if savedActive[id] == true then active[id] = true end
        if STANCE[savedStances[id]] then stances[id] = savedStances[id] end
        if active[id] and savedForms[id] and Roster.select(id, savedForms[id]) then forms[id] = savedForms[id] end
    end
    return active, stances, forms
end

function Companions.new(options)
    local fs, env = options.fs or Fs, options.env or _G
    local path = options.root .. "/squad.json"
    local active, stances, forms = stateFromDisk(fs, path, options.log)
    local handoff = options.handoff
    if handoff then
        active, stances, forms = handoff.active, handoff.stances, handoff.forms or {}
    else
        if not options.config.restore_squad then active, forms = {}, {} end
        for _, id in ipairs(Roster.order) do
            if Config.companion(options.config, id).stanceExplicit then stances[id] = nil end
        end
    end
    local self = setmetatable({
        fs = fs, path = path, env = env, clock = options.clock or os.clock,
        epoch = options.epoch or options.clock or os.clock,
        log = options.log, loop = options.loop, config = options.config, session = options.session,
        active = active, stances = stances, forms = forms, dirty = handoff and handoff.dirty,
        recovery = handoff, interruptedSpawn = handoff and handoff.spawn,
        native = Actor.new(env, Roster, handoff and handoff.spawnWatchers,
            handoff and handoff.spawnClasses), skills = Skills.new(env, options.log),
        tribe = SpawnTribe.new(env, handoff and handoff.pendingTribe),
        speedRestores = handoff and handoff.speedRestores or {},
        cleanup = handoff and handoff.cleanup or {},
        lateSpawns = handoff and handoff.lateSpawns or {}, autoRetries = {},
        entries = {}, serial = 0, keyQueue = {}, nextSurvey = -math.huge,
        events = {}, eventSeq = 0, eventsDirty = true,
        nextAuto = -math.huge, nextWrite = -math.huge, statusDirty = true, featuresDirty = true,
    }, Companions)
    if handoff then
        for id, saved in pairs(handoff.down or {}) do
            local entry = self:entry(id, saved.uid, saved.form, saved.tribeMode)
            entry.state, entry.downAt, entry.restoreAt = "down", saved.downAt, saved.restoreAt
        end
    end
    return self
end

function Companions:handoff()
    self:restoreTribe()
    self.eve = nil
    local actors, down, blocked = {}, {}, {}
    local guest = self.recovery and self.recovery.guest
    for id, entry in pairs(self.entries) do
        if id == GUEST then
            -- Retire the guest in the next game-thread pump after a soft reload.
            if entry.actor then guest = {entry = entry, worldKey = self.worldKey} end
        elseif entry.actor then
            actors[id] = {uid = entry.uid, lastTeleport = entry.lastTeleport, form = entry.def.form,
                holding = entry.holding,
                tribeMode = entry.tribeMode, settings = entry.settings, expectedActorType = entry.expectedActorType}
            Actor.stopMove(entry.actor)
            self:releasePassThrough(entry)
            Actor.forgetController(entry.actor)
        elseif entry.state == "down" then
            down[id] = {uid = entry.uid, form = entry.def.form, tribeMode = entry.tribeMode,
                downAt = entry.downAt, restoreAt = entry.restoreAt}
        elseif entry.restoreAt == math.huge then
            blocked[id] = true
        end
    end
    local spawn = self.spawn or self.interruptedSpawn
    if spawn then blocked[spawn.entry.def.id] = true end
    self:restoreOverrides()
    return {
        active = self.active, stances = self.stances, forms = self.forms, dirty = self.dirty, actors = actors,
        worldKey = self.worldKey, spawn = spawn, guest = guest,
        pendingTribe = self.tribe.pending, down = down, blocked = blocked,
        spawnWatchers = self.native.spawnWatchers, spawnClasses = self.native.classes,
        speedRestores = self.speedRestores, cleanup = self.cleanup, lateSpawns = self.lateSpawns,
    }
end

function Companions:configure(config)
    local previous = self.config
    self.config = config
    for _, id in ipairs(Roster.order) do
        local entry = self.entries[id]
        local old = entry and entry.settings or Config.companion(previous, id)
        local settings = Config.companion(config, id)
        local stanceChanged = old.stance ~= settings.stance or old.stanceExplicit ~= settings.stanceExplicit
        if stanceChanged and self.stances[id] then self.stances[id], self.dirty = nil, true end
        if entry then
            entry.settings = settings
            if stanceChanged then entry.requested = settings.stance end
            if stanceChanged then entry.treeRetryAt = nil end
        end
    end
    self.statusDirty = true
    self.featuresDirty = true
end

function Companions:entry(id, uid, form, tribeMode, guestDef)
    local settings = guestDef and GUEST_SETTINGS or Config.companion(self.config, id)
    local def = guestDef or Roster.select(id, form or self.forms[id] or settings.form)
    tribeMode = tribeMode or self.config.tribe_mode or "npc"
    self.serial = self.serial + 1
    local entry = {
        def = def, uid = uid or self.session .. "-" .. self.serial, settings = settings,
        requested = self.stances[id] or settings.stance, state = "lost",
        tribeMode = tribeMode, tribe = TRIBE[tribeMode],
        hidden = false, distance = 0, lastTeleport = -math.huge,
        follow = Follow.new(), followSlot = guestDef and 0 or FOLLOW_SLOTS[id], moveRequests = 0,
    }
    self.entries[id] = entry
    self.statusDirty = true
    return entry
end

function Companions:transition(entry, state)
    if entry.state == state then return end
    entry.state = state
    self.statusDirty = true
    self.log:write("state:" .. entry.def.id, entry.def.id .. " " .. state, state)
end

function Companions:recordEvent(id, action, code)
    local seq = self.eventSeq + 1
    self.eventSeq = seq
    self.events[(seq - 1) % EVENT_LIMIT + 1] = {seq = seq, id = id, action = action, code = code, at = self.epoch()}
    self.statusDirty, self.eventsDirty = true, true
end

function Companions:persist(now, writeSlot)
    if not self.dirty or now < self.nextWrite or not writeSlot() then return end
    local data = Json.encode({active = self.active, stance = self.stances, form = self.forms})
    local ok, reason = self.fs.writeAtomic(self.path, data)
    if ok then
        self.dirty = nil
    else
        self.nextWrite = now + 0.5
        self.log:write("squad_write", "Could not save squad.json: " .. tostring(reason))
    end
end

function Companions:markActive(id, active)
    local value = active and true or nil
    if self.active[id] ~= value then
        self.active[id], self.dirty = value, true
    end
end

function Companions:deactivate(id)
    self:markActive(id, false)
    self.autoRetries[id] = nil
    if self.forms[id] then self.forms[id], self.dirty = nil, true end
    self.entries[id], self.statusDirty = nil, true
end

function Companions:watchBattle()
    if self.hook or self.hookAttempted then return end
    self.hookAttempted = true
    local ok, pre, post = pcall(self.env.RegisterHook, BATTLE_HOOK, function(context, isBattle)
        -- Two wrappers of the same UObject are different Lua values; compare addresses.
        if self.eve and Actor.address(context:get()) == Actor.address(self.eve) then
            self.hookBattle = isBattle:get() == true
        end
    end)
    if ok and type(pre) == "number" and type(post) == "number" then
        self.hook = self.loop:trackHook(BATTLE_HOOK, pre, post)
    else
        self.log:write("battle_hook", "EVE battle event hook unavailable: " .. tostring(pre))
    end
    self.featuresDirty = true
end

function Companions:refreshBattleHook()
    for _, entry in pairs(self.entries) do
        if entry.actor and ((entry.requested == "retaliate" and #entry.skills > 0)
            or (entry.guestTree and entry.requested == true)) then return end
    end
    if self.hook and self.loop:dropHook(self.hook) then
        self.hook = nil
        self.hookBattle = false
        self.featuresDirty = true
    end
    self.hookAttempted = false
end

function Companions:treeMode(entry, requested)
    if entry.def.id == GUEST then
        return requested == true and entry.guestTree and self.inBattle and "native" or "passive"
    end
    if #entry.skills == 0 then return "passive" end
    if requested == "retaliate" then return self.inBattle and "retaliate" or "passive" end
    return requested
end

function Companions:wantedTree(entry, requested)
    if (requested == "retaliate" and #entry.skills > 0) or (entry.guestTree and requested == true) then
        self:watchBattle()
    end
    return self:treeMode(entry, requested)
end

function Companions:install(entry, mode)
    local called, ok, reason
    if entry.def.id == GUEST and entry.installed and entry.installed ~= mode
        and (entry.installed == "native" or entry.follow.request) then
        Actor.stopMove(entry.actor)
        entry.follow:resetMotion(true)
    end
    -- Every install builds and starts a native graph; record its cost on the game thread.
    local started = self.clock()
    if mode == "native" then
        called, ok, reason = pcall(Tree.installNative, entry.actor, entry.guestTree)
    else
        called, ok, reason = pcall(Tree.install, entry.actor, entry.def, mode, entry.uid, entry.skills)
    end
    local spent = (self.clock() - started) * 1000
    if not called or not ok then
        local detail = tostring(called and reason or ok)
        self.log:write("tree:" .. entry.def.id, string.format("%s tree failed (%s, %.2f ms): %s",
            entry.def.id, mode, spent, detail), "failed:" .. mode .. ":" .. detail)
        if mode == "native" then
            entry.guestTree, entry.requested, entry.combatReason = nil, false, "tree_unavailable"
            entry.installed, self.statusDirty = nil, true
            local fallback, failure = self:install(entry, "passive")
            return fallback, failure or detail
        end
        if entry.installed == "native" then
            Actor.stop(entry.actor, "SC passive tree failed")
            entry.installed = nil
        end
        return false, detail
    end
    entry.installed, entry.treeRetryAt = mode, nil
    -- Repeated installs of one mode share a log signature unless they exceed the pump budget.
    self.log:write("tree:" .. entry.def.id, string.format("%s tree installed (%s, %.2f ms)",
        entry.def.id, mode, spent), spent < SLOW_INSTALL_MS and "installed:" .. mode or nil)
    return true
end

function Companions:resolveGuestTree(def)
    local read, path = self.tribe:behaviorTreePath(def)
    if not read then return nil, "tree_unavailable" end
    if type(path) ~= "string" or not path:find("/BehaviorTree/Monster/", 1, true) then
        return nil, "no_monster_tree"
    end
    local name = path:match("/([^/]+)$")
    if name then
        local found, tree = pcall(self.env.StaticFindObject, path .. "." .. name)
        if found and Actor.valid(tree) then return tree end
    end
    return nil, "tree_unavailable"
end

local function timed(self, times, stage, fn, ...)
    local before = self.clock()
    local a, b = fn(...)
    times[#times + 1] = string.format("%s=%.2fms", stage, (self.clock() - before) * 1000)
    return a, b
end

function Companions:spawnLog(def, times, code)
    self.log:write(nil, "Summon " .. def.id .. " " .. code .. " " .. table.concat(times, " "))
end

function Companions:resolveDlc(def, allowLoad)
    local available = self.native:resolveClass(def, allowLoad) ~= nil
    if self.dlcAvailable ~= available then
        self.dlcAvailable, self.featuresDirty = available, true
    end
    return available
end

function Companions:restoreTribe()
    if self.tribe:hasPending() then self.featuresDirty = true end
    local ok, reason = self.tribe:restore()
    if not ok then self.log:write("tribe_restore", "CharacterTable restoration failed: " .. tostring(reason)) end
    return ok, reason
end

function Companions:checkOverride(ok, reason, key)
    if not ok then self.log:write(key, "Override " .. key .. " failed: " .. tostring(reason)) end
    return ok, reason
end

function Companions:restoreOverrides()
    local speedOk, speedReason = true, nil
    for _, entry in pairs(self.entries) do
        local ok, reason = self:restoreSpeed(entry)
        if not ok then speedOk, speedReason = nil, reason end
    end
    self.featuresDirty = true
    if not speedOk or next(self.speedRestores) then
        return false, "speed_failed", {detail = tostring(speedReason or "speed_restore_pending")}
    end
    return true, "ok"
end

function Companions:setSpeed(entry, value)
    if entry.originalRunSpeed == nil or self.speedRestores[entry.uid] then return end
    entry.speedTouched = true
    local speed, reason = Actor.setComponentRunSpeed(entry.speedComponent, value)
    if speed == nil then
        entry.speedRetryAt = self.clock() + 2
        return self:checkOverride(nil, reason, "speed_apply:" .. entry.def.id)
    end
    entry.runSpeed, entry.speedRetryAt = speed, nil
    entry.speedTouched = speed ~= entry.originalRunSpeed
    return speed
end

function Companions:captureSpeed(entry)
    if not entry.def.runSpeed then return end
    local pending = self.speedRestores[entry.uid]
    local speed, reason, movement = Actor.runSpeed(entry.actor)
    entry.speedComponent = movement
    entry.originalRunSpeed, entry.runSpeed = pending and pending.value or speed, speed
    if speed == nil then
        entry.originalRunSpeed = nil
        self:checkOverride(nil, reason, "speed_capture:" .. entry.def.id)
    elseif speed ~= entry.def.runSpeed then
        self:setSpeed(entry, entry.def.runSpeed)
    end
end

function Companions:restoreSpeed(entry)
    if not entry.speedTouched then return true end
    local component, original = entry.speedComponent, entry.originalRunSpeed
    local speed, reason = Actor.setComponentRunSpeed(component, original)
    if speed == nil then
        if Actor.valid(component) or Actor.valid(entry.actor) then
            self.speedRestores[entry.uid] = {
                actor = entry.actor, component = component, value = original, id = entry.def.id,
            }
            self.featuresDirty = true
        end
        return self:checkOverride(nil, reason, "speed_restore:" .. entry.def.id)
    end
    if self.speedRestores[entry.uid] then self.featuresDirty = true end
    self.speedRestores[entry.uid] = nil
    entry.runSpeed, entry.speedTouched = speed, nil
    return true
end

function Companions:retrySpeedRestores()
    for uid, pending in pairs(self.speedRestores) do
        local speed, reason = Actor.setComponentRunSpeed(pending.component, pending.value)
        if speed ~= nil or (not Actor.valid(pending.component) and not Actor.valid(pending.actor)) then
            self.speedRestores[uid] = nil
            for _, entry in pairs(self.entries) do
                if entry.uid == uid then entry.runSpeed, entry.speedTouched = speed, nil end
            end
        end
        if speed == nil then self:checkOverride(nil, reason, "speed_restore") end
    end
end

-- Pass-through with EVE (config pass_through). The EVE it was applied to is kept so the
-- pair can be released on dismissal, loss, world change and unload (actors are pooled).
function Companions:releasePassThrough(entry)
    if entry.passEve then
        Actor.passThrough(entry.actor, entry.passEve, false)
        entry.passEve, entry.passEveKey = nil, nil
    end
end

function Companions:ensurePassThrough(entry, eve)
    local wanted = self.config.pass_through ~= false
    local key = wanted and Actor.address(eve) or nil
    if entry.passEveKey == key then return end
    self:releasePassThrough(entry)
    if not wanted or not key then return end
    local ok, reason = Actor.passThrough(entry.actor, eve, true)
    if ok then
        entry.passEve, entry.passEveKey = eve, key
    else
        -- Do not retry every survey; a new EVE pawn tries again.
        entry.passEveKey = key
        self.log:write("pass:" .. entry.def.id, entry.def.id .. " pass-through failed: " .. tostring(reason))
    end
end

function Companions:retire(entry, object, worldKey, reason)
    Actor.stopMove(object)
    Actor.stop(object, reason)
    self:releasePassThrough(entry)
    local restored = self:restoreSpeed(entry)
    Actor.forgetController(object)
    if (restored or not Actor.valid(object)) and Actor.destroy(object) then
        return true
    end
    Actor.visibility(object, true)
    local id = entry.def.id
    -- A late arrival uses its own key so it cannot replace a companion's pending cleanup.
    self.cleanup[entry.cleanupKey or id] = {actor = object, uid = entry.uid, worldKey = worldKey,
        nextAt = self.clock() + 2}
    self.log:write("cleanup:" .. id, "Could not destroy " .. id .. "; cleanup pending")
    return false
end

function Companions:retryCleanup(ctx, now)
    for id, pending in pairs(self.cleanup) do
        if pending.worldKey ~= ctx.worldKey then
            self.cleanup[id] = nil
        elseif now >= pending.nextAt then
            pending.nextAt = now + 2
            if not self.speedRestores[pending.uid] and Actor.destroy(pending.actor) then
                self.cleanup[id] = nil
            end
        end
    end
end

function Companions:beginSpawn(id, ctx, form, internal, guestRow)
    local settings = not guestRow and Config.companion(self.config, id) or nil
    local def = guestRow and {id = GUEST, characterRow = guestRow, characterId = CodexRows[guestRow],
        classPath = "/Script/SB.SBCharacter", slotAngle = GUEST_ANGLE, slotRadius = Follow.radius("far", 0)}
        or Roster.select(id, form or (internal and self.forms[id]) or settings.form)
    local entry = self.entries[id]
    if entry and Actor.valid(entry.actor) then return nil, "already_active" end
    if self.cleanup[id] then return nil, "busy" end
    for _, pending in pairs(self.speedRestores) do
        if pending.id == id then return nil, "busy" end
    end
    local move = Actor.call(ctx.pawn, "GetMovementComponent")
    if Actor.call(move, "IsMovingOnGround") ~= true then return nil, "not_grounded" end
    local times = {}
    local available = guestRow ~= nil or timed(self, times, "class", function()
        if def.dlc then return self:resolveDlc(def, true) end
        if def.classUnconfirmed then return self.native:resolveClass(def, true) ~= nil end
        self.native:resolveClass(def, false)
        return true -- The native create path loads base-game characters by table ID.
    end)
    if not available then
        local code = def.dlc and "dlc_unavailable" or "form_unavailable"
        self:spawnLog(def, times, code)
        return nil, code
    end
    self.native:resolveNavigation()
    local point, rotation = timed(self, times, "projection", self.native.placement, self.native, def, ctx, false)
    if not point then self:spawnLog(def, times, "no_ground"); return nil, "no_ground" end
    local skills = guestRow and {} or timed(self, times, "skills", self.skills.audit, self.skills, def)
    entry = self:entry(id, nil, def.form, nil, guestRow and def)
    local overridden, detail = timed(self, times, "tribe_override", self.tribe.begin, self.tribe, def, entry.tribe, settings)
    if not overridden then
        self:spawnLog(def, times, "tribe_failed")
        return nil, "tribe_failed", {detail = tostring(detail)}
    end
    entry.expectedActorType = detail
    local spawn = {entry = entry, point = point, started = self.clock(), worldKey = ctx.worldKey, times = times,
        savedForm = form or (internal and self.forms[id]) or nil}
    spawn.candidates = timed(self, times, "watch", self.native.watchSpawn, self.native, def)
    if not timed(self, times, "request", self.native.request, self.native, def, ctx, point, rotation) then
        local _, code, data = self:abortSpawn(spawn, "spawn_failed")
        self:spawnLog(def, times, code)
        return nil, code, data
    end
    entry.skills = skills
    self:transition(entry, "spawning")
    return spawn
end

function Companions:claim(spawn, ctx, candidates, fallback)
    local best, bestDistance, bestAddress
    local guest = spawn.entry.def.id == GUEST
    local registered = {}
    for _, entry in pairs(self.entries) do
        local address = Actor.address(entry.actor)
        if address then registered[address] = true end
    end
    for _, pending in pairs(self.cleanup) do
        local address = Actor.address(pending.actor)
        if address then registered[address] = true end
    end
    local pawnAddress = guest and Actor.address(ctx.pawn)
    if pawnAddress then registered[pawnAddress] = true end
    local first, last, step = 1, #candidates, 1
    if guest then first, last, step = last, first, -1 end
    -- Guests are arbitrary characters: their first spawn may load assets and play an
    -- entrance, so allow a wider radius and only take one that already carries our tribe.
    local radius2 = guest and 500^2 or fallback and 150^2 or 400^2
    for i = first, last, step do
        local object = candidates[i]
        local address = Actor.address(object)
        if address and not registered[address] and Actor.inWorld(object, ctx)
            and not Actor.hidden(object) then
            local pos = Actor.position(object)
            local distance = pos and Actor.distance2(pos, spawn.point)
            if distance and distance <= radius2
                and ((not fallback and not guest) or Actor.tribe(object) == spawn.entry.tribe) then
                if guest then return object end
                -- Pool reuse may emit no creation notice. In that case require a
                -- single matching actor close to the requested placement.
                if fallback and best and bestAddress ~= address then return nil end
                if not bestDistance or distance < bestDistance then
                    best, bestDistance, bestAddress = object, distance, address
                end
            end
        end
    end
    return best
end

function Companions:abortSpawn(spawn, code)
    self.native:finishSpawn(spawn.entry.def, spawn.candidates)
    local restored, reason = self:restoreTribe()
    if not restored then return false, "tribe_failed", {detail = tostring(reason)} end
    return false, code
end

function Companions:pollSpawn(spawn, ctx, state, now, interrupted)
    local entry, def, times = spawn.entry, spawn.entry.def, spawn.times
    local guest = def.id == GUEST
    local age = now - spawn.started
    local limit = guest and GUEST_CLAIM_SECONDS or 2
    if ctx and ctx.worldKey ~= spawn.worldKey then
        return self:abortSpawn(spawn, "world_changed")
    end
    if not ctx or state == "paused" then
        if interrupted then return nil end
        if age >= limit then
            local restored, reason = self:restoreTribe()
            if not restored then
                self.native:finishSpawn(def, spawn.candidates)
                return false, "tribe_failed", {detail = tostring(reason)}
            end
            -- Retain already observed guests for cleanup, without keeping the broad watch open.
            if guest then self.native:finishSpawn(def, spawn.candidates) end
            return false, "spawn_timeout"
        end
        return nil
    end
    if age >= 0.4 then
        local object
        if spawn.candidates and #spawn.candidates > 0 then
            object = timed(self, times, "claim_notify", self.claim, self, spawn, ctx, spawn.candidates)
        end
        if not guest and not object and not spawn.scanned and not interrupted and state == "playable"
            and age >= 1.5 and age < 2 then
            spawn.scanned = true
            object = timed(self, times, "claim_scan", function()
                return self:claim(spawn, ctx, self.native:scan(def) or {}, true)
            end)
        end
        if object then
            self.native:finishSpawn(def, spawn.candidates)
            local restored, detail = timed(self, times, "tribe_restore", self.restoreTribe, self)
            -- The base-class notification can report any character. Do not retire
            -- a guest candidate that lacks the requested allegiance.
            if guest and Actor.tribe(object) ~= entry.tribe then
                return false, "tribe_failed", {detail = tostring(detail or "spawn_tribe_mismatch")}
            end
            if not restored or interrupted or state ~= "playable" or age >= limit then
                local cleaned = self:retire(entry, object, ctx.worldKey, "SC interrupted")
                if not restored then return false, "tribe_failed", {detail = tostring(detail), cleanup = cleaned} end
                return false, interrupted and "world_changed" or age >= limit and "spawn_timeout" or "not_playable"
            end
            entry.actor, entry.claimedAt = object, now
            local marked, reason = timed(self, times, "tag_tribe", self.native.mark, self.native,
                object, entry.uid, entry.tribe)
            if marked then
                timed(self, times, "run_speed", self.captureSpeed, self, entry)
                if guest then
                    entry.guestTree, entry.combatReason = timed(self, times, "guest_tree", self.resolveGuestTree, self, def)
                    entry.requested = entry.guestTree ~= nil
                end
                local mode = self:wantedTree(entry, entry.requested)
                marked, reason = timed(self, times, "tree", self.install, self, entry, mode)
            end
            if not marked then
                local cleaned = self:retire(entry, object, ctx.worldKey, "SC summon failed")
                entry.actor = nil
                return false, "tree_failed", {detail = tostring(reason), cleanup = cleaned}
            end
            if guest then
                self:transition(entry, "following")
                return true, "ok", {row = def.characterRow}
            end
            self:markActive(def.id, true)
            self.autoRetries[def.id] = nil
            if self.forms[def.id] ~= spawn.savedForm then
                self.forms[def.id], self.dirty = spawn.savedForm, true
            end
            self:transition(entry, "following")
            local passive = #entry.skills == 0
            return true, passive and "passive_only" or "ok", {uid = entry.uid, form = def.form,
                tribeMode = entry.tribeMode, expectedActorType = entry.expectedActorType,
                stance = passive and "passive" or entry.requested}
        end
    end
    if age >= limit then
        -- Guests watch every character class, so a late notice cannot identify one safely.
        if guest or interrupted then return self:abortSpawn(spawn, "spawn_timeout") end
        -- The game may still create the character after this receipt. Restore the table now
        -- and keep this summon's creation notices open so a late arrival can be retired.
        local restored, reason = self:restoreTribe()
        if not restored then
            self.native:finishSpawn(def, spawn.candidates)
            return false, "tribe_failed", {detail = tostring(reason)}
        end
        spawn.lateUntil = now + LATE_WATCH_SECONDS
        return false, "spawn_timeout"
    end
end

-- Retire a companion that arrives after its summon timed out, within the same world and
-- the watch window. watchSpawn may hand the class's notices to a newer summon; the newer
-- summon then owns those arrivals and finishSpawn leaves its buffer alone.
function Companions:watchLateArrivals(ctx, now)
    local spawns = self.lateSpawns
    for i = #spawns, 1, -1 do
        local spawn = spawns[i]
        local def = spawn.entry.def
        local moved = ctx and ctx.worldKey ~= spawn.worldKey
        local ended = moved or now >= spawn.lateUntil
        if not ended and ctx and spawn.candidates and #spawn.candidates > 0 then
            local object = self:claim(spawn, ctx, spawn.candidates)
            if object then
                local stand = {def = def, uid = spawn.entry.uid, cleanupKey = def.id .. "@" .. spawn.entry.uid}
                local removed = self:retire(stand, object, ctx.worldKey, "SC late arrival")
                self.log:write("late:" .. def.id, def.id .. " arrived after its summon timed out; "
                    .. (removed and "removed" or "removal pending"), spawn.entry.uid)
                ended = true
            end
        end
        if ended then
            self.native:finishSpawn(def, spawn.candidates)
            table.remove(spawns, i)
            if not moved then self:resumeAutomatic(def.id, now) end
        end
    end
end

-- An automatic return blocked by an unconfirmed summon is retried once that summon is
-- settled, at most AUTO_RETRY_LIMIT times until a summon of this companion succeeds.
function Companions:resumeAutomatic(id, now)
    local entry = self.entries[id]
    if id == GUEST or not self.active[id] or not entry or entry.actor
        or entry.state ~= "lost" or entry.restoreAt ~= math.huge then return end
    local tries = (self.autoRetries[id] or 0) + 1
    if tries > AUTO_RETRY_LIMIT then return end
    self.autoRetries[id] = tries
    entry.restoreAt = now + 2
    self.log:write("retry:" .. id, id .. " automatic return rescheduled after an unconfirmed summon ("
        .. tries .. "/" .. AUTO_RETRY_LIMIT .. ")", entry.uid .. ":" .. tries)
end

function Companions:warp(entry, ctx, now, reason, offscreen)
    if self.movementWaiting then return false, "not_grounded" end
    if reason ~= "out_of_range" and now < entry.lastTeleport + 5 then return false, "cooldown" end
    if now < (entry.nextWarpAttempt or -math.huge) then return false, "no_ground" end
    entry.nextWarpAttempt = now + 1
    -- A second stall soon after the first: place her beside EVE instead of off screen.
    if reason == "stalled" then
        if entry.lastStallWarp and now - entry.lastStallWarp < 15 then offscreen = false end
        entry.lastStallWarp = now
    end
    local started = self.clock()
    local ok, code, moved = self.native:teleport(entry, ctx, offscreen)
    local placementMs = math.floor((self.clock() - started) * 1000 + 0.5)
    if moved then
        entry.lastTeleport = now
        Actor.stopMove(entry.actor)
        entry.follow:resetMotion()
    end
    if not ok then return false, code end
    entry.nextWarpAttempt = nil
    self.log:write("teleport:" .. entry.def.id, entry.def.id .. " teleported (" .. reason .. ", "
        .. (offscreen and "off screen" or "beside EVE") .. ", placement " .. placementMs .. " ms)", reason .. ":" .. now)
    if entry.def.id ~= GUEST and reason ~= "recall" then self:recordEvent(entry.def.id, "recall", "ok") end
    return true, "ok"
end

function Companions:toggleHold(id)
    local entries, holding = {}, false
    for _, member in ipairs(id and {id} or Roster.order) do
        local entry = self.entries[member]
        if entry and Actor.valid(entry.actor) then
            entries[#entries + 1] = entry
            if not entry.holding then holding = true end
        end
    end
    if #entries == 0 then
        self:recordEvent(id or "all", "hold", "not_active")
        return false, "not_active"
    end

    local action = holding and "hold" or "follow"
    local failure
    for _, entry in ipairs(entries) do
        if holding ~= (entry.holding == true) then
            local code = "ok"
            -- Cancel our outstanding path once. The companion's combat tree keeps running.
            if holding and entry.follow.request and Actor.moveStatus(entry.actor) ~= 0 then
                local stopped, reason = Actor.stopMove(entry.actor)
                if not stopped then
                    self.log:write("hold:" .. entry.def.id, "Could not stop follow path: " .. tostring(reason))
                    code = "not_playable"
                    failure = code
                end
            end
            if code == "ok" then
                entry.holding = holding or nil
                entry.follow:resetMotion()
                if not entry.hidden then self:transition(entry, holding and "holding" or "following") end
            end
            self:recordEvent(entry.def.id, action, code)
        end
    end
    return failure == nil, failure or "ok", failure == nil and {holding = holding} or nil
end

function Companions:act(cmd, id, args, ctx, now)
    local entry = self.entries[id]
    if cmd == "dismiss" then
        if not entry and not self.active[id] then return false, "not_active" end
        if entry then
            local restored, detail = self:restoreSpeed(entry)
            if not restored and Actor.valid(entry.actor) then
                return false, "speed_failed", {detail = tostring(detail)}
            end
        end
        if entry and Actor.valid(entry.actor) then
            self:releasePassThrough(entry)
            Actor.stopMove(entry.actor)
            entry.follow:resetMotion()
            Actor.stop(entry.actor, "SC dismiss")
            if not Actor.destroy(entry.actor) then
                entry.installed = nil
                return false, "dismiss_failed"
            end
        end
        if entry then Actor.forgetController(entry.actor) end
        self:deactivate(id)
        self.log:write("state:" .. id, id .. " dismissed", "dismissed")
        return true, "ok"
    end
    if not entry or not Actor.valid(entry.actor) then return false, "not_active" end
    if cmd == "recall" then return self:warp(entry, ctx, now, "recall", false) end
    if cmd == "set_guest_combat" then
        if not entry.guestTree then return false, "guest_follow_only" end
        -- The survey may need to keep the guest passive while a warp is pending.
        if args.fight then
            self:watchBattle()
        elseif entry.installed == "native" then
            local ok, detail = self:install(entry, "passive")
            if not ok then return false, "tree_failed", {detail = detail} end
        end
        entry.requested, self.statusDirty = args.fight, true
        return true, "ok", {fight = args.fight}
    end
    if #entry.skills == 0 and args.stance ~= "passive" then return false, "passive_only" end
    local mode = self:wantedTree(entry, args.stance)
    local ok, detail = true
    if not entry.follow:isRegrouping() then ok, detail = self:install(entry, mode) end
    if not ok then
        -- The old graph is still intact on a readback failure. On an engine
        -- install failure, the next survey can recover the selected stance.
        entry.installed = nil
        return false, "tree_failed", {detail = detail}
    end
    entry.requested = args.stance
    if self.stances[id] ~= args.stance then self.stances[id], self.dirty = args.stance, true end
    self.statusDirty = true
    return true, "ok"
end

function Companions:newJob(cmd, ids, args, now, internal)
    local job = {cmd = cmd, ids = ids, args = args, index = 1, nextAt = now,
        results = Json.array(), internal = internal}
    self.job = job
    return job
end

-- SB-UE4SS 1.3 has no Lua unload callback. Run this on the game thread before
-- asking the loader to remove the mod. Suspend spawning until a fresh load.
function Companions:prepareUnload()
    -- A late-arrival watch must finish first so nothing it would retire is left behind.
    if self.job or self.interruptedSpawn or self.recovery or #self.lateSpawns > 0 then
        return reply(false, "busy")
    end
    if self.state ~= "playable" or not self.contextReady then
        for _, entry in pairs(self.entries) do
            if Actor.valid(entry.actor) then return reply(false, "not_playable") end
        end
    end
    self.suspended, self.statusDirty, self.featuresDirty = true, true, true
    for _, entry in pairs(self.entries) do
        if entry.actor then self:retire(entry, entry.actor, self.worldKey, "SC unload") end
    end
    self.entries, self.keyQueue = {}, {}
    if next(self.cleanup) then return reply(false, "dismiss_failed", {cleanupPending = true}) end
    local restored, reason = self:restoreTribe()
    local ok, code, data = self:restoreOverrides()
    if not restored then return reply(false, "tribe_failed", {detail = tostring(reason)}) end
    self.unloadReady = ok
    return reply(ok, code, data)
end

function Companions:command(name, args)
    local guestCommand = GUEST_COMMAND[name]
    local single = BATCH[name] or guestCommand or name
    local function reject(code)
        if not guestCommand and EVENT_COMMAND[single] then
            local id = not BATCH[name] and type(args) == "table" and rawget(args, "id")
            self:recordEvent(type(id) == "string" and Roster.select(id) and id or "all", single, code)
        end
        return reply(false, code)
    end
    if type(args) ~= "table" or args == Json.null or getmetatable(args) ~= nil then
        return reject("invalid_args")
    end
    if name == "prepare_unload" then return self:prepareUnload() end
    if self.suspended then return reject("suspended") end
    local ids
    if guestCommand then
        local keyName = name == "summon_guest" and "row" or name == "set_guest_combat" and "fight"
        for key in pairs(args) do
            if key ~= keyName then return reject("invalid_args") end
        end
        if name == "summon_guest" and (type(args.row) ~= "string" or not CodexRows[args.row]) then
            return reject("invalid_row")
        end
        if name == "set_guest_combat" and type(args.fight) ~= "boolean" then return reject("invalid_args") end
        ids = {GUEST}
    elseif BATCH[name] then
        if name == "summon_all" and args.form ~= nil then return reject("invalid_args") end
        ids = Roster.order
    elseif name == "hold" and args.id == nil then
        ids = {"all"}
    else
        if type(args.id) ~= "string" or not Roster.select(args.id) then
            return reject("invalid_id")
        end
        if name == "summon" and args.form ~= nil
            and (type(args.form) ~= "string" or not Roster.select(args.id, args.form)) then
            return reject("invalid_form")
        end
        if name == "set_stance" and not STANCE[args.stance] then return reject("invalid_stance") end
        ids = {args.id}
    end
    if self.state ~= "playable" or not self.worldKey or not self.contextReady then return reject("not_playable") end
    if self.job or self.interruptedSpawn then return reject("busy") end
    local job = self:newJob(single, ids, args, self.clock())
    return function()
        if not job.done then return nil end
        -- Normally the receipt follows the saved squad. A failing save keeps retrying in
        -- the background and must not hold the receipt, which would stall later commands.
        if self.dirty and self.clock() < job.doneAt + PERSIST_WAIT_SECONDS then return nil end
        if not BATCH[name] then
            local result = job.results[1]
            return reply(result.ok, result.code, result.data)
        end
        return reply(job.failure == nil, job.failure or "ok", {results = job.results})
    end
end

function Companions:queueKey(name, args)
    if not self.suspended and #self.keyQueue < 4 then
        self.keyQueue[#self.keyQueue + 1] = {name = name, args = args}
    end
end

function Companions:recordJob(now, ok, code, data)
    local job = self.job
    local id = job.ids[job.index]
    job.results[#job.results + 1] = {id = id, ok = ok, code = code, data = data}
    if id ~= GUEST and EVENT_COMMAND[job.cmd] and not (data and data.skipped) and (job.cmd ~= "hold" or not job.noticed) then
        self:recordEvent(id, job.revive and "revive" or job.cmd, ok and "ok" or code)
        job.noticed = true
    end
    if job.internal and code ~= "ok" then
        self.log:write("job:" .. job.cmd .. ":" .. id, job.cmd .. " " .. id .. " " .. code)
    end
    if not ok then
        job.failure = job.failure or code
        if job.cmd == "summon" and code ~= "already_active" then
            local entry = self.entries[id]
            local retry = code == "not_grounded" or code == "no_ground" or code == "not_playable" or code == "busy"
            if self.active[id] then
                if job.revive and retry then
                    job.revive.restoreAt = now + 2
                    self.entries[id], self.statusDirty = job.revive, true
                else
                    entry = entry or self:entry(id)
                    self:transition(entry, "lost")
                    entry.restoreAt = retry and now + 2 or math.huge
                end
            elseif entry and not entry.actor then
                self.entries[id], self.statusDirty = nil, true
            end
        end
    end
    job.index, job.nextAt = job.index + 1, now + 0.3
    if job.index > #job.ids then
        if id ~= GUEST and EVENT_COMMAND[job.cmd] and not job.noticed then self:recordEvent("all", job.cmd, "not_active") end
        job.done, job.doneAt, self.job = true, now, nil
        if job.internal then self.nextAuto = now + 0.3 end
    end
end

function Companions:advanceJob(ctx, state, now)
    local job = self.job
    if self.spawn then
        local spawn = self.spawn
        local ok, code, data = self:pollSpawn(spawn, ctx, state, now, false)
        if ok ~= nil then
            self.spawn = nil
            if spawn.lateUntil then
                -- Watch for a late arrival without blocking later commands.
                self.lateSpawns[#self.lateSpawns + 1] = spawn
            elseif code == "spawn_timeout" and (not ctx or state == "paused") then
                -- Preserve the remaining check for cleanup after gameplay resumes.
                self.interruptedSpawn = spawn
            end
            self:spawnLog(spawn.entry.def, spawn.times, code)
            self:recordJob(now, ok, code, data)
        end
        return
    end
    if now < job.nextAt then return end
    local id = job.ids[job.index]
    if state ~= "playable" or not ctx then self:recordJob(now, false, "not_playable"); return end
    if job.cmd == "hold" then
        job.noticed = true
        self:recordJob(now, self:toggleHold(job.args.id))
        return
    end
    if job.cmd == "summon" then
        local entry = self.entries[id]
        if entry and entry.state == "down" and not job.revive then
            self:recordJob(now, false, "already_active")
            return
        end
        if self.tribe:hasPending() then
            self:recordJob(now, false, "tribe_failed")
            return
        end
        local guestRow = id == GUEST and job.args.row or nil
        if guestRow and entry then
            local ok, code, data = self:act("dismiss", id, job.args, ctx, now)
            if not ok then self:recordJob(now, ok, code, data); return end
        end
        local spawn, code, data = self:beginSpawn(id, ctx, job.args.form, job.internal, guestRow)
        self.spawn = spawn
        if not spawn then self:recordJob(now, false, code, data) end
        return
    end
    if #job.ids > 1 and (job.cmd == "dismiss" or job.cmd == "recall")
        and not self.entries[id] and not self.active[id] then
        self:recordJob(now, true, "ok", {skipped = true})
        return
    end
    if #job.ids > 1 and job.cmd == "recall" and not Actor.valid(self.entries[id] and self.entries[id].actor) then
        self:recordJob(now, true, "ok", {skipped = true})
        return
    end
    self:recordJob(now, self:act(job.cmd, id, job.args, ctx, now))
end

function Companions:changeWorld(key)
    if self.worldKey and key ~= self.worldKey then
        if self.spawn then self:abortSpawn(self.spawn, "world_changed") end
        self:restoreOverrides()
        for id, entry in pairs(self.entries) do
            if id == GUEST and entry.actor then
                self:retire(entry, entry.actor, self.worldKey, "SC world changed")
            else
                self:releasePassThrough(entry)
                Actor.forgetController(entry.actor)
            end
        end
        if self.job then
            self.spawn = nil
            while self.job do self:recordJob(self.clock(), false, "world_changed") end
        end
        for id, entry in pairs(self.entries) do
            if entry.state ~= "down" then self.entries[id] = nil end
        end
        self.keyQueue = {}
        self.playableSince, self.lastEve, self.lastEveAt, self.inBattle, self.hookBattle = nil, nil, nil, false, false
        self.travelEve = nil
        self.lastEveSkill, self.specialSince, self.normalSince, self.movementWaiting = nil, nil, nil, nil
        self.statusDirty = true
    end
    self.worldKey = key
    if self.suspended then return end
    for _, id in ipairs(Roster.order) do
        if self.active[id] and not self.entries[id] then self:entry(id) end
    end
end

function Companions:recover(ctx, state, now)
    local recovery = self.recovery
    if recovery.guest then
        local guest = recovery.guest
        self:retire(guest.entry, guest.entry.actor, guest.worldKey, "SC reload")
        recovery.guest = nil
    end
    if recovery.worldKey and recovery.worldKey ~= ctx.worldKey then self.recovery = nil; return end
    local eve = Actor.position(ctx.pawn)
    if not eve then return end
    self.recovery = nil
    for _, id in ipairs(Roster.order) do
        local prior = recovery.actors[id]
        if prior and self.active[id] then self:recoverEntry(id, prior, ctx, state, eve, now) end
        local entry = self.entries[id]
        if entry and entry.state == "lost" and recovery.blocked and recovery.blocked[id] then
            entry.restoreAt = math.huge
        end
    end
end

function Companions:recoverEntry(id, prior, ctx, state, eve, now)
    local def = Roster.select(id, prior.form)
    if not def then return end
    local best, bestDistance
    for _, object in ipairs(self.native:scan(def) or {}) do
        if Actor.inWorld(object, ctx) and Actor.taggedUid(object) == prior.uid then
            local pos = Actor.position(object)
            local d = pos and Actor.distance2(pos, eve)
            if d and d <= 50000^2 and (not bestDistance or d < bestDistance) then
                best, bestDistance = object, d
            end
        end
    end
    if not best then return end
    local settings = Config.companion(self.config, id)
    if prior.settings and (prior.settings.stance ~= settings.stance
        or prior.settings.stanceExplicit ~= settings.stanceExplicit) then
        if self.stances[id] then self.stances[id], self.dirty = nil, true end
    end
    local entry = self:entry(id, prior.uid, def.form, prior.tribeMode or "drone")
    entry.actor, entry.skills = best, self.skills:audit(def)
    entry.lastTeleport, entry.expectedActorType = prior.lastTeleport, prior.expectedActorType
    entry.holding = prior.holding
    local ok = self.native:mark(best, prior.uid, entry.tribe)
    if not ok then
        self:lose(entry, now, true)
        return
    end
    self:captureSpeed(entry)
    if Actor.hidden(best) then
        entry.hidden = true
        self:transition(entry, "hidden")
    elseif state == "playable" then
        if self:install(entry, self:wantedTree(entry, entry.requested)) then
            self:transition(entry, entry.holding and "holding" or "following")
        else
            self:lose(entry, now, true)
        end
    end
end

function Companions:lose(entry, now, destroy, down)
    if destroy then
        self:retire(entry, entry.actor, self.worldKey, "SC lost")
    else
        self:restoreSpeed(entry)
        self:releasePassThrough(entry)
        Actor.stopMove(entry.actor)
        Actor.forgetController(entry.actor)
    end
    entry.actor, entry.hidden, entry.distance = nil, false, 0
    entry.holding = nil
    if entry.def.id == GUEST then self:deactivate(GUEST); return end
    if down then self:recordEvent(entry.def.id, "down", "ok") end
    if down and entry.settings.survival.revive then
        entry.downAt, entry.reviveRemaining = now, math.ceil(entry.settings.survival.revive_delay)
        self:transition(entry, "down")
    elseif down then
        self:deactivate(entry.def.id)
    else
        entry.restoreAt = now + 2
        self:transition(entry, "lost")
    end
end

function Companions:updateDown(entry, now)
    if not entry.settings.survival.revive then self:deactivate(entry.def.id); return end
    local remaining = math.max(0, math.ceil(entry.downAt + entry.settings.survival.revive_delay - now))
    if entry.reviveRemaining ~= remaining then entry.reviveRemaining, self.statusDirty = remaining, true end
end

function Companions:followActions(entry, ctx, now, desired, actions, position)
    local canMove = true
    for _, action in ipairs(actions) do
        local name, value = action.name, action.argument
        if name == "installTree" then
            if now >= (entry.treeRetryAt or -math.huge) then
                local ok = self:install(entry, value)
                entry.follow:applied(action, ok, now)
                if not ok then entry.treeRetryAt = now + 2 end
                canMove = ok and entry.installed ~= "native"
            else
                canMove = false
            end
            if not canMove and action.reason == "enterRegroup" then desired = "fighting" end
        elseif name == "setSpeed" then
            if now >= (entry.speedRetryAt or -math.huge) then self:setSpeed(entry, value) end
        elseif canMove and name == "warp" then
            local ok = self:warp(entry, ctx, now, action.reason, action.offscreen)
            entry.follow:applied(action, ok, now)
            if not ok and desired == "regrouping" then desired = "following" end
        elseif canMove and name == "moveToActor" then
            local code, _, attempted = Actor.moveToActor(entry.actor, ctx.pawn, value)
            if code ~= nil or attempted then entry.moveRequests = entry.moveRequests + 1 end
            entry.follow:applied(action, code == 2, now)
        elseif canMove and name == "moveToPoint" then
            local point = self.native:projectPoint(ctx.pawn, value)
            if entry.follow:projected(point, position) then
                local ok, _, attempted = self.native:moveToPoint(entry.actor, point)
                if ok or attempted then entry.moveRequests = entry.moveRequests + 1 end
                entry.follow:applied(action, ok, now)
                if ok then desired = "following" end
            end
        elseif name == "stopMove" then
            Actor.stopMove(entry.actor)
            entry.follow:resetMotion()
        end
    end
    return desired
end

function Companions:surveyEntry(entry, ctx, state, view, now)
    if state == "cinematic" then
        if not entry.hidden and Actor.valid(entry.actor) then
            local _, actions = entry.follow:step({now = now, cinematic = true, hidden = false})
            self:followActions(entry, ctx, now, "hidden", actions)
            Actor.stop(entry.actor, "SC cinematic")
            if Actor.visibility(entry.actor, true) then
                entry.hidden = true
                self:transition(entry, "hidden")
            end
        end
        return
    end
    if not Actor.valid(entry.actor) then self:lose(entry, now, false, true); return end
    local position = Actor.position(entry.actor)
    if not position then return end
    local distance2 = Actor.distance2(position, view.eve)
    if not entry.holding and distance2 > DOWN_DISTANCE2 and not entry.follow:travelPending() then
        -- Visible companions may still be in the scene, and one hidden for a cutscene is
        -- ours to remove. Other hidden distant actors may already be in the game's pool.
        -- A fast travel is not a defeat: the follow module warps the companion after EVE arrives.
        self:lose(entry, now, entry.hidden or not Actor.hidden(entry.actor), true)
        return
    end
    if self.movementWaiting and not entry.holding then
        if not entry.movementStopped then
            Actor.stopMove(entry.actor)
            entry.follow:resetMotion(true)
            entry.movementStopped = true
        end
        if entry.installed == "native" and not self.inBattle and now >= (entry.treeRetryAt or -math.huge) then
            if not self:install(entry, "passive") then entry.treeRetryAt = now + 2 end
        end
        if not entry.hidden then self:transition(entry, "idle") end
        return
    end
    entry.movementStopped = nil
    if entry.hidden then
        if not entry.returnWarped then
            entry.returnWarped = entry.holding or self:warp(entry, ctx, now, "cinematic", false)
        end
        if entry.returnWarped and now >= (entry.treeRetryAt or -math.huge) then
            local mode = entry.follow:isRegrouping() and "passive" or self:wantedTree(entry, entry.requested)
            if self:install(entry, mode) and Actor.visibility(entry.actor, false) then
                entry.hidden, entry.returnWarped = false, nil
                self:transition(entry, entry.holding and "holding" or "following")
            else
                Actor.stop(entry.actor, "SC restore failed")
                Actor.visibility(entry.actor, true)
                entry.treeRetryAt = now + 2
            end
        end
        return
    end
    -- The game can hide our companions on its own (seen 2026-11-27, cause unknown) and leave
    -- them hidden with collision on. Outside cutscenes, show them again after 2 seconds.
    if Actor.hidden(entry.actor) then
        entry.gameHiddenSince = entry.gameHiddenSince or now
        if now >= entry.gameHiddenSince + 2 then
            entry.gameHiddenSince = nil
            Actor.invoke(entry.actor, "SetActorHiddenInGame", false)
            self.log:write("unhide:" .. entry.def.id, entry.def.id .. " was hidden by the game; shown again",
                "unhide:" .. entry.def.id .. ":" .. math.floor(now))
        end
    else
        entry.gameHiddenSince = nil
    end
    self:ensurePassThrough(entry, ctx.pawn)
    local distance = math.floor(math.sqrt(distance2) / 10 + 0.5) * 10
    if entry.distance ~= distance then entry.distance, self.statusDirty = distance, true end
    local guest = entry.def.id == GUEST
    local mode = self:wantedTree(entry, entry.requested)
    local observeCombat = not guest or entry.installed == "native" and mode == "native"
    local desired, actions = entry.follow:step({
        now = now, slot = entry.followSlot, settings = entry.settings, position = position,
        eve = view.eve, eveVelocity = view.velocity, yaw = view.yaw,
        eveBattle = (not guest or mode == "native") and view.battle,
        standAngle = guest and GUEST_ANGLE or nil,
        claimedAt = entry.claimedAt, holding = entry.holding,
        speed2 = not entry.holding and Actor.speed2(entry.actor),
        moveStatus = not entry.holding and Actor.moveStatus(entry.actor),
        moveType = observeCombat and not entry.holding and Actor.lastMoveType(entry.actor),
        skill = observeCombat and not entry.holding and Actor.runningSkill(entry.actor),
        installed = entry.installed,
        battleMode = mode, speed = entry.runSpeed,
        originalSpeed = entry.originalRunSpeed, runSpeed = entry.def.runSpeed, catchSpeed = entry.def.catchSpeed,
    })
    self:transition(entry, self:followActions(entry, ctx, now, desired, actions, position))
end

function Companions:updateBattle(eve, now)
    if Actor.runningSkill(eve) then self.lastEveSkill = now end
    local recentSkill = self.lastEveSkill ~= nil and now < self.lastEveSkill + SKILL_BATTLE_HOLD
    local polled = Actor.call(eve, "IsBattle")
    local battle = polled == true or self.hookBattle == true or recentSkill
    if battle ~= (self.inBattle == true) then
        self.inBattle, self.statusDirty = battle, true
        self.log:write("battle", "EVE battle " .. (battle and "on" or "off") .. " (poll=" .. tostring(polled)
            .. ", hook=" .. tostring(self.hookBattle == true) .. ", skill=" .. tostring(recentSkill) .. ")")
    end
end

function Companions:updateMovement(eve, now)
    local mode = Actor.get(Actor.movement(eve), "MovementMode")
    if mode == 3 or mode == 4 or mode == 5 or mode == 6 then
        self.normalSince = nil
        self.specialSince = self.specialSince or now
        if now >= self.specialSince + MOVEMENT_HOLD then self.movementWaiting = true end
    elseif mode == 1 or mode == 2 then
        self.specialSince = nil
        self.normalSince = self.normalSince or now
        if now >= self.normalSince + MOVEMENT_HOLD then self.movementWaiting = nil end
    else
        self.specialSince, self.normalSince = nil, nil
    end
end

function Companions:survey(ctx, state, now)
    if now < self.nextSurvey then return end
    self.nextSurvey = now + 0.25
    for _, entry in pairs(self.entries) do
        if entry.state == "down" then self:updateDown(entry, now) end
    end
    if ctx then
        self:updateMovement(ctx.pawn, now)
    else
        self.specialSince, self.normalSince = nil, nil
    end
    if state ~= "playable" and state ~= "cinematic" then
        self.lastEve, self.lastEveAt = nil, nil
        for _, entry in pairs(self.entries) do entry.follow:pauseMotion() end
        return
    end
    local eve = state == "playable" and Actor.position(ctx.pawn)
    if state == "playable" and not eve then return end
    local previous, previousAt = self.lastEve, self.lastEveAt
    -- Keep the travel sample through menus and cinematics on the same map.
    local jumped = eve and self.travelEve and Actor.distance2(eve, self.travelEve) > TRAVEL_DISTANCE2
    if eve then self.travelEve = eve end
    self.lastEve, self.lastEveAt = eve or nil, eve and now or nil
    local view = {}
    if eve then
        self:updateBattle(ctx.pawn, now)
        view.battle = self.inBattle
        view.eve, view.yaw = eve, Actor.controlYaw(ctx.controller)
        view.velocity = Actor.velocity(ctx.pawn)
        -- Native event movement can change the position without reporting velocity.
        if previous and now > previousAt and (not view.velocity
            or (view.velocity.X == 0 and view.velocity.Y == 0)) then
            local elapsed = now - previousAt
            view.velocity = {X = (eve.X - previous.X) / elapsed, Y = (eve.Y - previous.Y) / elapsed}
        end
    end
    -- A jump is travel even during special movement: the travel flag keeps a distant
    -- companion from counting as defeated, and the warp itself waits for normal movement.
    for _, id in ipairs(Roster.order) do
        local entry = self.entries[id]
        if entry and entry.actor then
            if jumped then
                if entry.holding then entry.holding, self.statusDirty = nil, true end
                entry.follow:travel(now)
            end
            self:surveyEntry(entry, ctx, state, view, now)
        end
    end
    local guest = self.entries[GUEST]
    if guest and guest.actor then
        if jumped then guest.follow:travel(now) end
        self:surveyEntry(guest, ctx, state, view, now)
    end
end

function Companions:pump(ctx, state, writeSlot)
    local now = self.clock()
    if not ctx and self.contextReady then
        -- Restore while the old component is still writable during travel.
        for _, entry in pairs(self.entries) do self:restoreSpeed(entry) end
    end
    self.state, self.contextReady = state, ctx ~= nil
    if ctx then self:changeWorld(ctx.worldKey) end
    local eve = ctx and ctx.pawn
    if self.eve ~= eve then
        self.eve, self.inBattle, self.hookBattle, self.lastEveSkill = eve, false, false, nil
        self.specialSince, self.normalSince = nil, nil
    end
    if ctx and state == "playable" then
        self.playableSince = self.playableSince or now
        if next(self.cleanup) then self:retryCleanup(ctx, now) end
        if self.navigationWorld ~= ctx.worldKey then
            self.navigationWorld = ctx.worldKey
            self.native:resolveNavigation()
        end
        if self.dlcAvailable == nil then
            local before = self.clock()
            local available = self:resolveDlc(Roster.scarlet, true)
            self.log:write("dlc_probe", string.format("Scarlet class available=%s class=%.2fms",
                tostring(available), (self.clock() - before) * 1000))
        end
    else
        self.playableSince = nil
        self.keyQueue = {}
    end
    if now >= (self.nextRestore or -math.huge)
        and (not self.spawn and self.tribe:hasPending() or next(self.speedRestores)) then
        self.nextRestore = now + 2
        if not self.spawn then self:restoreTribe() end
        self:retrySpeedRestores()
        self.featuresDirty = true
    end
    if ctx and self.recovery and (state == "playable" or state == "cinematic") then self:recover(ctx, state, now) end
    if ctx then
        self:survey(ctx, state, now)
    else
        self:survey(nil, "paused", now)
    end
    if #self.lateSpawns > 0 then self:watchLateArrivals(ctx, now) end
    if self.interruptedSpawn then
        local spawn = self.interruptedSpawn
        local ok, code = self:pollSpawn(spawn, ctx, state, now, true)
        if ok ~= nil then
            self:spawnLog(spawn.entry.def, spawn.times, code)
            self.interruptedSpawn = nil
            -- The summon is settled: its arrival was retired, none was observed, or the map
            -- changed (which rebuilds the squad's entries, leaving nothing blocked to resume).
            self:resumeAutomatic(spawn.entry.def.id, now)
        end
    elseif self.job then
        self:advanceJob(ctx, state, now)
    elseif ctx and state == "playable" and not self.suspended then
        if #self.keyQueue > 0 then
            local key = table.remove(self.keyQueue, 1)
            local id = key.args.id
            local entry = id and self.entries[id]
            local cmd = entry and (entry.actor or entry.state == "down") and "dismiss" or "summon"
            if key.name == "recall_all" then
                self:newJob("recall", Roster.order, {}, now, true)
            elseif key.name == "hold" then
                self:command("hold", key.args)
            else
                self:newJob(cmd, {id}, {}, now, true)
            end
            if self.job then self:advanceJob(ctx, state, now) end
        elseif now >= self.playableSince + 2 and now >= self.nextAuto then
            for _, id in ipairs(Roster.order) do
                local entry = self.entries[id]
                local down = entry and entry.state == "down"
                if self.active[id] and entry and not entry.actor and now >= (entry.restoreAt or -math.huge)
                    and (not down or (not self.movementWaiting and entry.settings.survival.revive
                        and now >= entry.downAt + entry.settings.survival.revive_delay)) then
                    local job = self:newJob("summon", {id}, {}, now, true)
                    if down then job.revive = entry end
                    self:advanceJob(ctx, state, now)
                    break
                end
            end
        end
    end
    self:refreshBattleHook()
    self:persist(now, writeSlot)
end

function Companions:status()
    if not self.statusDirty then return end
    self.statusDirty = false
    local results = Json.array()
    for _, id in ipairs(Roster.order) do
        local entry = self.entries[id]
        if entry then
            results[#results + 1] = {id = id, uid = entry.uid, state = entry.state,
                stance = entry.skills and #entry.skills == 0 and "passive" or entry.requested,
                distance = entry.distance, hidden = entry.hidden, holding = entry.holding,
                form = entry.def.form, forms = FORM_OPTIONS[id],
                tribe_mode = entry.tribeMode, reviveRemaining = entry.state == "down" and entry.reviveRemaining or nil}
        end
    end
    local events
    if self.eventsDirty then
        self.eventsDirty = false
        events = Json.array()
        for seq = math.max(1, self.eventSeq - EVENT_LIMIT + 1), self.eventSeq do
            events[#events + 1] = self.events[(seq - 1) % EVENT_LIMIT + 1]
        end
    end
    local guest = self.entries[GUEST]
    return results, events, guest and {row = guest.def.characterRow, state = guest.state, distance = guest.distance,
        canFight = guest.guestTree ~= nil, fight = guest.requested == true, combatReason = guest.combatReason}
end

function Companions:features()
    if not self.featuresDirty then return end
    self.featuresDirty = false
    local roster = Json.array()
    for _, id in ipairs(Roster.order) do
        local def = Roster[id]
        local state = "available"
        if def.dlc and not self.dlcAvailable then state = self.dlcAvailable == nil and "unknown" or "unavailable" end
        roster[#roster + 1] = {id = id, name = def.name, dlc = def.dlc, state = state, forms = FORM_OPTIONS[id],
            defaultForm = def.defaultForm, configuredForm = Config.companion(self.config, id).form}
    end
    local features = self.config.features or Config.defaults().features
    return {commands = Json.array(Companions.commands), companions = roster,
        config_error = self.config.config_error, battleHook = self.hook ~= nil,
        tribe_mode = self.config.tribe_mode or "npc",
        tribe_restore_pending = not self.spawn and self.tribe:hasPending(),
        speed_restore_pending = next(self.speedRestores) ~= nil,
        preparedForUnload = self.unloadReady == true, survival = features.survival, scaling = features.scaling}
end

return Companions
