-- Companions.new{root, session, config, log, loop, env?, fs?, clock?, handoff?}.
-- :command(name, args) returns a bridge result or a continuation for a squad job.
-- :queueKey(name, args) queues an input edge; :pump(ctx, state, writeSlot)
-- advances transitions, at most one job step, late-arrival watches for timed-out
-- summons and any pending squad publication. A receipt waits at most two seconds
-- after its job for squad.json to be saved.
-- :status(throttleDistance?) returns changed companions, recent events, primary guest, worldSpawns, and all guests.
-- :features() returns changed capabilities; :handoff() is for soft reload.
local Actor = require("sc_companion_actor")
local CodexRows = require("sc_codex_rows")
local Config = require("sc_config")
local Roster = require("sc_roster")
local Skills = require("sc_skills")
local Impact = require("sc_impact")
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
local GUEST_MISSING = "guest_missing"
local GUEST_SLOTS = {"guest", "guest_2", "guest_3", "guest_4", "guest_5", "guest_6"}
local GUEST_ANGLES = {140, -140, 105, -105, 165, -165}
local GUEST_INDEX = {}
for index, slot in ipairs(GUEST_SLOTS) do GUEST_INDEX[slot] = index end
local ALL_SLOTS = {}
for _, id in ipairs(Roster.order) do ALL_SLOTS[#ALL_SLOTS + 1] = id end
for _, slot in ipairs(GUEST_SLOTS) do ALL_SLOTS[#ALL_SLOTS + 1] = slot end
local function isGuestSlot(id) return GUEST_INDEX[id] ~= nil or id == GUEST_MISSING end

local WORLD_SPAWN = "world"
local WORLD_SPAWN_LIMIT = 12
local CODEX_ROLES = {ally = true, enemy = true, wild = true}
local STANCE_CYCLE = {retaliate = "assist", assist = "passive", passive = "retaliate"}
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
    "clear_codex", "summon_last_codex", "cycle_stance", "toggle_pass_through", "refresh_appearance",
    "reload_config", "prepare_unload", "ping", "status_now"}

local MESSAGES = {
    ok = {en = "Completed.", zh = "已完成。"},
    not_playable = {en = "Wait for normal gameplay.", zh = "请等待恢复正常游玩。"},
    not_grounded = {en = "Stand on the ground first.", zh = "请先站在地面上。"},
    dlc_unavailable = {en = "Scarlet's DLC is unavailable.", zh = "红莲所需的 DLC 不可用。"},
    no_ground = {en = "No navigable ground nearby.", zh = "附近没有可用的落点。"},
    spawn_timeout = {en = "The game did not identify a unit belonging to this summon.", zh = "游戏未返回能确认归属的召唤单位。"},
    controller_failed = {en = "The companion controller could not possess the pawn.", zh = "同伴控制器未能接管角色。"},
    brain_failed = {en = "The companion behavior component could not start.", zh = "同伴的行为树组件未能启动。"},
    collision_failed = {en = "Could not confirm companion collision.", zh = "同伴碰撞状态未能确认。"},
    visibility_failed = {en = "Could not confirm companion visibility.", zh = "同伴显示状态未能确认。"},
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
    codex_empty = {en = "Select a Codex unit first.", zh = "请先在图鉴中选择或召唤一个角色。"},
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
    local message = MESSAGES[code] or MESSAGES.ok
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
        fs = fs, path = path, configPath = options.root .. "/config.json",
        env = env, clock = options.clock or os.clock,
        epoch = options.epoch or options.clock or os.clock,
        log = options.log, loop = options.loop, config = options.config, session = options.session,
        active = active, stances = stances, forms = forms, dirty = handoff and handoff.dirty,
        recovery = handoff, interruptedSpawn = handoff and handoff.spawn,
        native = Actor.new(env, Roster, handoff and handoff.spawnWatchers,
            handoff and handoff.spawnClasses), skills = Skills.new(env, options.log),
        impact = Impact.new(env, options.log, handoff and handoff.impact),
        tribe = SpawnTribe.new(env, handoff and handoff.pendingTribe),
        treeAssets = handoff and handoff.treeAssets or {},
        speedRestores = handoff and handoff.speedRestores or {},
        cleanup = handoff and handoff.cleanup or {},
        worldSpawns = {}, hostilePeers = {}, lastCodex = handoff and handoff.lastCodex or nil,
        lateSpawns = handoff and handoff.lateSpawns or {}, autoRetries = {},
        ownedByAddress = {}, unitBattleEvents = {},
        entries = {}, serial = 0, keyQueue = {}, nextSurvey = -math.huge,
        events = {}, eventSeq = 0, eventsDirty = true,
        nextAuto = -math.huge, nextWrite = -math.huge, statusDirty = true, distanceDirty = false,
        nextDistancePublish = -math.huge, featuresDirty = true,
    }, Companions)
    if handoff then
        for id, saved in pairs(handoff.down or {}) do
            local entry = self:entry(id, saved.uid, saved.form, saved.tribeMode)
            entry.state, entry.downAt, entry.restoreAt = "down", saved.downAt, saved.restoreAt
        end
    end
    return self
end

local function owns(object, uid, worldKey, unconfirmed)
    if not worldKey or not Actor.valid(object) or not Actor.inWorld(object, {worldKey = worldKey}) then return false end
    local tagged, story = Actor.inspectTags(object)
    if story then return false end
    return unconfirmed == true or tagged == uid
end

function Companions:handoff()
    self:restoreTribe()
    self.eve = nil
    local actors, down, blocked, guests, worldSpawns = {}, {}, {}, {}, {}
    if self.recovery then
        if self.recovery.actors then
            for id, prior in pairs(self.recovery.actors) do actors[id] = prior end
        end
        if self.recovery.blocked then
            for id, flag in pairs(self.recovery.blocked) do blocked[id] = flag end
        end
        if self.recovery.guests then
            for _, item in ipairs(self.recovery.guests) do guests[#guests + 1] = item end
        elseif self.recovery.guest then
            guests[#guests + 1] = self.recovery.guest
        end
        if self.recovery.worldSpawns then
            for _, item in ipairs(self.recovery.worldSpawns) do worldSpawns[#worldSpawns + 1] = item end
        end
    end
    for _, item in ipairs(self.worldSpawns) do worldSpawns[#worldSpawns + 1] = item end
    for id, entry in pairs(self.entries) do
        if isGuestSlot(id) then
            -- Retire guests in the next game-thread pump after a soft reload.
            if entry.actor then guests[#guests + 1] = {entry = entry, worldKey = self.worldKey} end
        elseif entry.actor and owns(entry.actor, entry.uid, self.worldKey) then
            actors[id] = {uid = entry.uid, actor = entry.actor, skills = entry.skills, auditPending = entry.auditPending, lastTeleport = entry.lastTeleport, form = entry.def.form,
                holding = entry.holding,
                tribeMode = entry.tribeMode, settings = entry.settings, expectedActorType = entry.expectedActorType}
            Actor.stopMove(entry.actor)
            self:restoreAppearance(entry)
            self:releasePassThrough(entry)
            Actor.forgetController(entry.actor)
        elseif entry.state == "down" then
            down[id] = {uid = entry.uid, form = entry.def.form, tribeMode = entry.tribeMode,
                downAt = entry.downAt, restoreAt = entry.restoreAt}
        elseif entry.actor or entry.restoreAt == math.huge then
            blocked[id] = true
        end
    end
    local spawn = self.spawn or self.interruptedSpawn
    if spawn then blocked[spawn.entry.slotId or spawn.entry.def.id] = true end
    self:restoreOverrides()
    return {
        active = self.active, stances = self.stances, forms = self.forms, dirty = self.dirty, actors = actors,
        worldKey = self.worldKey or (self.recovery and self.recovery.worldKey),
        spawn = spawn, guest = guests[1], guests = guests,
        worldSpawns = worldSpawns, lastCodex = self.lastCodex,
        pendingTribe = self.tribe.pending, impact = self.impact:handoff(), down = down, blocked = blocked,
        spawnWatchers = self.native.spawnWatchers, spawnClasses = self.native.classes,
        treeAssets = self.treeAssets,
        speedRestores = self.speedRestores, cleanup = self.cleanup, lateSpawns = self.lateSpawns,
    }
end

function Companions:configure(config)
    local previous = self.config
    local prevNative = previous.native_ai ~= false and previous.disable_grabs == false
    local nextNative = config.native_ai ~= false and config.disable_grabs == false
    local nativeChanged = prevNative ~= nextNative
    local impactChanged = (previous.reduce_impact ~= false) ~= (config.reduce_impact ~= false)
    local nextTribeMode = config.tribe_mode or "npc"
    local tribeChanged = (previous.tribe_mode or "npc") ~= nextTribeMode
    self.config = config
    self.nextImpactCheck = nil
    for _, id in ipairs(ALL_SLOTS) do
        local entry = self.entries[id]
        if entry and tribeChanged then
            if Actor.valid(entry.actor) then
                self.pendingTribeRefresh = true
            else
                entry.tribeMode, entry.tribe = nextTribeMode, TRIBE[nextTribeMode]
            end
        end
    end
    for _, id in ipairs(Roster.order) do
        local entry = self.entries[id]
        local old = entry and entry.settings or Config.companion(previous, id)
        local settings = Config.companion(config, id)
        local stanceChanged = old.stance ~= settings.stance or old.stanceExplicit ~= settings.stanceExplicit
        if stanceChanged and self.stances[id] then self.stances[id], self.dirty = nil, true end
        if entry then
            local hatChanged = id == "scarlet" and (old.hide_hat == true) ~= (settings.hide_hat == true)
            entry.settings = settings
            if stanceChanged then entry.requested = settings.stance end
            if stanceChanged or nativeChanged or impactChanged then
                entry.treeRetryAt, entry.nativeCooldownUntil, entry.vetoCooldownUntil, entry.vetoEvePos = nil, nil, nil, nil
                if impactChanged and entry.installed and entry.installed ~= "native" then
                    entry.installed, entry.installedSense = nil, nil
                end
                if nextNative and entry.def.boss and not entry.nativeTree and owns(entry.actor, entry.uid, self.worldKey) then
                    entry.nativeTree = self:resolveGuestTree(entry.def, entry.actor)
                end
            end
            if hatChanged and owns(entry.actor, entry.uid, self.worldKey) then
                self:syncAppearance(entry)
            end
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
    local guestIndex = GUEST_INDEX[id]
    local entry = {
        slotId = id, order = self.serial,
        def = def, uid = uid or self.session .. "-" .. self.serial, settings = settings,
        requested = self.stances[id] or settings.stance, state = "lost",
        tribeMode = tribeMode, tribe = TRIBE[tribeMode],
        hidden = false, distance = 0, lastTeleport = -math.huge,
        follow = Follow.new(), followSlot = guestIndex and ((guestIndex - 1) % 3) or (guestDef and 0 or FOLLOW_SLOTS[id]),
        moveRequests = 0,
    }
    self.entries[id] = entry
    self.statusDirty = true
    return entry
end

function Companions:transition(entry, state)
    if entry.state == state then return end
    entry.state = state
    self.statusDirty = true
    local label = entry.slotId or entry.def.id
    self.log:write("state:" .. label, label .. " " .. state, state)
end

function Companions:recordEvent(id, action, code)
    local seq = self.eventSeq + 1
    self.eventSeq = seq
    self.events[(seq - 1) % EVENT_LIMIT + 1] = {seq = seq, id = id, action = action, code = code, at = self.epoch()}
    self.statusDirty, self.eventsDirty = true, true
end

function Companions:persist(now, writeSlot)
    if self.pendingConfigMutators and #self.pendingConfigMutators > 0 and now >= (self.nextConfigWrite or -math.huge) then
        if not writeSlot() then return end
        local mutators = self.pendingConfigMutators
        self.pendingConfigMutators = nil
        local parsed
        if Fs.exists(self.configPath) then
            local raw = Fs.read(self.configPath, 16 * 1024)
            parsed = raw and Json.decode(raw:gsub("^\239\187\191", "")) or nil
        else
            parsed = {}
        end
        if type(parsed) == "table" and parsed ~= Json.null then
            for _, mutator in ipairs(mutators) do mutator(parsed) end
            local ok, reason = Fs.writeAtomic(self.configPath, Json.encode(parsed) .. "\n")
            if not ok then
                self.pendingConfigMutators = mutators
                self.nextConfigWrite = now + 0.5
                self.log:write("config_write", "Could not save config.json: " .. tostring(reason))
            end
        end
        return
    end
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

function Companions:syncOwnedAddresses()
    local map = {}
    for _, entry in pairs(self.entries) do
        local addr = entry.actor and Actor.address(entry.actor) or nil
        entry.addr = addr
        if addr then map[addr] = true end
    end
    self.ownedByAddress = map
end

function Companions:watchBattle()
    if self.hook or self.hookAttempted then return end
    self.hookAttempted = true
    local ok, pre, post = pcall(self.env.RegisterHook, BATTLE_HOOK, function(context, isBattle)
        pcall(function()
            if not context or not isBattle then return end
            -- Two wrappers of the same UObject are different Lua values; compare addresses.
            local addr = Actor.address(context:get())
            if not addr then return end
            local active = isBattle:get() == true
            if self.eveAddress and addr == self.eveAddress then
                self.battleEvent = active
            end
            if self.ownedByAddress and self.ownedByAddress[addr] then
                self.unitBattleEvents[addr] = active
            end
        end)
    end)
    if ok and type(pre) == "number" and type(post) == "number" then
        self.hook = self.loop:trackHook(BATTLE_HOOK, pre, post)
    else
        self.log:write("battle_hook", "EVE battle event hook unavailable: " .. tostring(pre))
    end
    self.featuresDirty = true
end

function Companions:refreshBattleHook()
    local allowSquadNative = self.config.native_ai ~= false and self.config.disable_grabs == false
    for _, entry in pairs(self.entries) do
        if entry.actor and ((entry.requested == "retaliate" and #entry.skills > 0)
            or (entry.guestTree and entry.requested == true)
            or (entry.nativeTree and allowSquadNative and entry.requested ~= "passive")) then
            return
        end
    end
    if self.hook and self.loop:dropHook(self.hook) then
        self.hook = nil
        self.hookBattle, self.battleEvent, self.unitBattleEvents = false, nil, {}
        self.featuresDirty = true
    end
    self.hookAttempted = false
end

function Companions:anyInCombat()
    if self.inBattle == true then return true end
    for _, entry in pairs(self.entries) do
        if entry.actor and (entry.unitBattle == true or entry.hasValidLock == true or entry.state == "fighting") then
            return true
        end
    end
    return false
end

function Companions:updateUnitBattle(entry, now)
    local addr = entry.addr or Actor.address(entry.actor)
    local event = addr and self.unitBattleEvents[addr]
    if addr then self.unitBattleEvents[addr] = nil end
    local grace = entry.claimedAt and now < entry.claimedAt + 1.5
    local polled = Actor.call(entry.actor, "IsBattle")
    if grace then
        entry.lastUnitBattlePoll = polled
        entry.hookUnitBattle, entry.unitBattleUntil, entry.unitBattle = false, nil, false
        return
    end
    if event ~= nil then
        entry.hookUnitBattle = event
        entry.unitBattleUntil = event and (now + SKILL_BATTLE_HOLD) or nil
    elseif entry.lastUnitBattlePoll == true and polled == false then
        entry.hookUnitBattle, entry.unitBattleUntil = false, nil
    elseif entry.lastUnitBattlePoll == false and polled == true then
        -- Boss pawns often keep IsBattle() == true permanently after spawn or combat;
        -- only a fresh false -> true rising edge starts a brief alert window.
        entry.unitBattleUntil = math.max(entry.unitBattleUntil or 0, now + 3)
    end
    entry.lastUnitBattlePoll = polled
    if entry.unitBattleUntil ~= nil and now >= entry.unitBattleUntil and entry.hasValidLock ~= true then
        entry.hookUnitBattle, entry.unitBattleUntil = false, nil
    end
    entry.unitBattle = entry.hookUnitBattle == true
        or (entry.unitBattleUntil ~= nil and now < entry.unitBattleUntil)
end

function Companions:treeMode(entry, requested, now)
    local currentNow = now or self.clock()
    local allowNative = currentNow >= (entry.nativeCooldownUntil or -math.huge) and not entry.eveLeaving
    local engaged = self.inBattle == true or entry.unitBattle == true
        or entry.hasValidLock == true or self.squadHasLock == true
    if entry.def.id == GUEST then
        entry.def.canSense = requested == true and entry.guestTree ~= nil and allowNative
            and not entry.follow:isRegrouping()
        return requested == true and entry.guestTree and allowNative and engaged and "native" or "passive"
    end
    local canNative = self.config.native_ai ~= false and self.config.disable_grabs == false
        and entry.nativeTree ~= nil and allowNative
    if (#entry.skills == 0 and not canNative) or requested == "passive"
        or (requested == "retaliate" and not engaged) then
        return "passive"
    end
    if entry.holding then return #entry.skills > 0 and "guard" or "passive" end
    if canNative and engaged then return "native" end
    return #entry.skills > 0 and requested or "passive"
end

function Companions:wantedTree(entry, requested, now)
    local allowSquadNative = self.config.native_ai ~= false and self.config.disable_grabs == false
    if (requested == "retaliate" and #entry.skills > 0) or (entry.guestTree and requested == true)
        or (entry.nativeTree and allowSquadNative and requested ~= "passive") then
        self:watchBattle()
    end
    return self:treeMode(entry, requested, now)
end

function Companions:install(entry, mode)
    local called, ok, reason
    local label = entry.slotId or entry.def.id
    local nativeAsset = entry.guestTree or entry.nativeTree
    if (entry.def.id == GUEST or nativeAsset) and entry.installed and entry.installed ~= mode
        and (entry.installed == "native" or mode == "native" or entry.follow.request) then
        Actor.stopMove(entry.actor)
        entry.follow:resetMotion(true)
    end
    -- Starting or resuming a graph still runs on the game thread.
    local started = self.clock()
    if mode == "native" then
        called, ok, reason = pcall(Tree.installNative, entry.actor, nativeAsset)
    else
        called, ok, reason = pcall(Tree.install, entry.actor, entry.def, mode, entry.uid, entry.skills,
            entry.tribeMode == "drone", self.config.reduce_impact ~= false)
    end
    local spent = (self.clock() - started) * 1000
    if not called or not ok then
        local detail = tostring(called and reason or ok)
        self.log:write("tree:" .. label, string.format("%s tree failed (%s, %.2f ms): %s",
            label, mode, spent, detail), "failed:" .. mode .. ":" .. detail)
        if mode == "native" then
            if entry.def.id == GUEST then
                entry.guestTree, entry.requested, entry.combatReason = nil, false, "tree_unavailable"
                entry.def.canSense = false
                entry.installed, entry.installedSense, self.statusDirty = nil, nil, true
                local fallback, failure = self:install(entry, "passive")
                return fallback, failure or detail
            end
            entry.nativeTree, entry.installed, entry.installedSense = nil, nil, nil
            local fallbackMode = self:treeMode(entry, entry.requested)
            local fallback, failure = self:install(entry, fallbackMode)
            return fallback, failure or detail
        end
        if entry.installed == "native" then
            Actor.stop(entry.actor, "SC passive tree failed")
            entry.installed, entry.installedSense = nil, nil
        end
        return false, detail
    end
    entry.installed, entry.installedSense, entry.treeRetryAt = mode, (mode == "passive" and entry.def.canSense == true), nil
    -- Repeated installs of one mode share a log signature unless they exceed the pump budget.
    self.log:write("tree:" .. label, string.format("%s tree installed (%s, %.2f ms)",
        label, mode, spent), spent < SLOW_INSTALL_MS and "installed:" .. mode or nil)
    return true
end

function Companions:resolveGuestTree(def, actor)
    if type(self.tribe.behaviorTreePath) ~= "function" then return nil, "tree_unavailable" end
    local read, path = self.tribe:behaviorTreePath(def)
    if not read then return nil, "tree_unavailable" end
    if type(path) ~= "string" or not path:find("/BehaviorTree/Monster/", 1, true) then
        return nil, "no_monster_tree"
    end
    local name = path:match("/([^/]+)$")
    if name then
        local objectPath = path .. "." .. name
        local cached = self.treeAssets[objectPath]
        if cached == false then return nil, "tree_unavailable" end
        if Actor.valid(cached) then return cached end
        -- Read the already-attached BehaviorTree asset directly off the spawned pawn's
        -- BrainComponent before calling StaticFindObject (which walks GUObjectArray when
        -- bUseUObjectArrayCache = false and costs ~30ms per call).
        local function readBrainTree(comp)
            if not Actor.valid(comp) then return nil end
            local asset = Actor.get(comp, "DefaultBehaviorTreeAsset")
            if Actor.valid(asset) then return asset end
            asset = Actor.get(comp, "BTAsset")
            if Actor.valid(asset) then return asset end
            return nil
        end
        local brainTree = actor and (readBrainTree(Actor.get(actor, "BrainComponent"))
            or readBrainTree(Actor.get(Actor.call(actor, "GetController"), "BrainComponent")))
        if Actor.valid(brainTree) then
            local fullName = Actor.call(brainTree, "GetFullName")
            if type(fullName) ~= "string" or fullName:find(name, 1, true) then
                self.treeAssets[objectPath] = brainTree
                return brainTree
            end
        end
        local found, tree = pcall(self.env.StaticFindObject, objectPath)
        if found and Actor.valid(tree) then
            self.treeAssets[objectPath] = tree
            return tree
        end
        if self.env.LoadAsset ~= nil and not self.native.spawnWatchers["/Script/SB.SBCharacter"] then
            pcall(self.env.LoadAsset, path)
            found, tree = pcall(self.env.StaticFindObject, objectPath)
            if found and Actor.valid(tree) then
                self.treeAssets[objectPath] = tree
                return tree
            end
        end
        self.treeAssets[objectPath] = false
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

function Companions:resolveDlc(def)
    local now = self.clock()
    if self.native:resolveClass(def, false) ~= nil then
        self.dlcRetryAt = nil
        if self.dlcAvailable ~= true then self.dlcAvailable, self.featuresDirty = true, true end
        return true
    end
    if self.dlcAvailable == false and now < (self.dlcRetryAt or -math.huge) then
        return false
    end
    -- Avoid synchronous LoadAsset (StaticLoadObject -> FlushAsyncLoading) on heavy character
    -- Blueprints inside Lua: ServerRequest_CreateActor streams DLC characters natively in C++,
    -- and pollSpawn reports dlc_unavailable if the class remains absent after the spawn window.
    if self.env.LoadAsset ~= nil then
        return true
    end
    self.dlcRetryAt = now + 30
    if self.dlcAvailable ~= false then self.dlcAvailable, self.featuresDirty = false, true end
    return false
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
    local impactOk, impactReason = self.impact:restoreAll()
    self.featuresDirty = true
    if not speedOk or next(self.speedRestores) then
        return false, "speed_failed", {detail = tostring(speedReason or "speed_restore_pending")}
    end
    if not impactOk then
        return false, "tribe_failed", {detail = tostring(impactReason or "impact_restore_pending")}
    end
    return true, "ok"
end

function Companions:setSpeed(entry, value)
    if entry.originalRunSpeed == nil or self.speedRestores[entry.uid] then return end
    local label = entry.slotId or entry.def.id
    entry.speedTouched = true
    local speed, reason = Actor.setComponentRunSpeed(entry.speedComponent, value)
    if speed == nil then
        entry.speedRetryAt = self.clock() + 2
        return self:checkOverride(nil, reason, "speed_apply:" .. label)
    end
    entry.runSpeed, entry.speedRetryAt = speed, nil
    entry.speedTouched = speed ~= entry.originalRunSpeed
    return speed
end

function Companions:captureSpeed(entry)
    if not entry.def.runSpeed then return end
    local label = entry.slotId or entry.def.id
    local pending = self.speedRestores[entry.uid]
    local speed, reason, movement = Actor.runSpeed(entry.actor)
    entry.speedComponent = movement
    entry.originalRunSpeed, entry.runSpeed = pending and pending.value or speed, speed
    if speed == nil then
        entry.originalRunSpeed = nil
        self:checkOverride(nil, reason, "speed_capture:" .. label)
    elseif speed ~= entry.def.runSpeed then
        self:setSpeed(entry, entry.def.runSpeed)
    end
end

function Companions:restoreSpeed(entry)
    if not entry.speedTouched then return true end
    local label = entry.slotId or entry.def.id
    local tagged, story = Actor.inspectTags(entry.actor)
    if story or (tagged and tagged ~= entry.uid) then
        self.speedRestores[entry.uid], entry.speedTouched = nil, nil
        return true
    end
    local component = Actor.valid(entry.speedComponent) and entry.speedComponent or Actor.movement(entry.actor)
    local original = entry.originalRunSpeed
    local speed, reason = Actor.setComponentRunSpeed(component, original)
    if speed == nil then
        if Actor.valid(component) or Actor.valid(entry.actor) then
            self.speedRestores[entry.uid] = {
                actor = entry.actor, component = component, value = original, id = label,
                worldKey = self.worldKey, tries = 0,
            }
            self.featuresDirty = true
        end
        return self:checkOverride(nil, reason, "speed_restore:" .. label)
    end
    if self.speedRestores[entry.uid] then self.featuresDirty = true end
    self.speedRestores[entry.uid] = nil
    entry.runSpeed, entry.speedTouched = speed, nil
    return true
end

function Companions:retrySpeedRestores()
    for uid, pending in pairs(self.speedRestores) do
        local crossWorld = pending.worldKey ~= nil and self.worldKey ~= nil and pending.worldKey ~= self.worldKey
        local tagged, story = Actor.inspectTags(pending.actor)
        local foreign = crossWorld or story or (tagged ~= nil and tagged ~= uid)
        local component = Actor.valid(pending.component) and pending.component or Actor.movement(pending.actor)
        local speed, reason
        if not foreign then
            pending.tries = (pending.tries or 0) + 1
            speed, reason = Actor.setComponentRunSpeed(component, pending.value)
        end
        if foreign or speed ~= nil or (not Actor.valid(component) and not Actor.valid(pending.actor))
            or (pending.tries or 0) >= 5 then
            self.speedRestores[uid] = nil
            for _, entry in pairs(self.entries) do
                if entry.uid == uid then entry.runSpeed, entry.speedTouched = speed, nil end
            end
        end
        if not foreign and speed == nil then self:checkOverride(nil, reason, "speed_restore") end
    end
end

-- Pass-through with EVE and friendly peers (config pass_through). The references are kept so
-- every pair can be released on dismissal, loss, world change and unload (actors are pooled).
function Companions:releasePassThrough(entry)
    if entry.peerIgnored then
        for _, peer in pairs(entry.peerIgnored) do
            if Actor.valid(entry.actor) and Actor.valid(peer) then
                Actor.ignorePeer(entry.actor, peer, false)
            end
        end
        entry.peerIgnored = nil
    end
    if entry.passEve then
        Actor.passThrough(entry.actor, entry.passEve, false, entry.passState)
        entry.passEve, entry.passEveKey, entry.passState, entry.nextPassRefresh = nil, nil, nil, nil
    end
end

function Companions:syncAppearance(entry)
    if not entry or not Actor.valid(entry.actor) then return end
    entry.targetState = entry.targetState or {}
    Actor.setUntargetableFlag(entry.actor, entry.tribeMode == "drone", entry.targetState)
    if not entry.def or entry.def.id ~= "scarlet" then return end
    Actor.cleanScarletVisuals(entry.actor, self.env)
    entry.hatState = entry.hatState or {}
    Actor.setScarletHatHidden(entry.actor, entry.settings and entry.settings.hide_hat == true, self.env, entry.hatState)
end

function Companions:restoreAppearance(entry)
    if not entry then return end
    if entry.targetState then
        if Actor.valid(entry.actor) then
            Actor.setUntargetableFlag(entry.actor, false, entry.targetState)
        end
        entry.targetState = nil
    end
    if not entry.hatState then return end
    if entry.hatState.hidden and Actor.valid(entry.actor) then
        Actor.setScarletHatHidden(entry.actor, false, self.env, entry.hatState)
    end
    entry.hatState = nil
end

function Companions:disownPooled(entry)
    entry.hatState, entry.targetState = nil, nil
    entry.peerIgnored = nil
    entry.passEve, entry.passEveKey, entry.passState, entry.nextPassRefresh = nil, nil, nil, nil
    Actor.forgetController(entry.actor)
    self.speedRestores[entry.uid], entry.speedTouched, entry.actor = nil, nil, nil
end

function Companions:ensurePassThrough(entry, eve, now, combatSolid)
    local wanted = self.config.pass_through ~= false
    local key = wanted and (self.eveAddress or Actor.address(eve)) or nil
    local refreshDelay = 2 + ((entry.order or 0) % 4) * 0.25
    local solid = combatSolid == true
    if entry.passEveKey ~= key then
        self:releasePassThrough(entry)
        if not wanted or not key then return end
        local state = {}
        local ok, reason = Actor.passThrough(entry.actor, eve, true, state, solid)
        if ok then
            entry.passEve, entry.passEveKey, entry.passState = eve, key, state
            entry.nextPassRefresh = (now or self.clock()) + refreshDelay
        else
            -- Do not retry every survey; a new EVE pawn tries again.
            entry.passEveKey = key
            local label = entry.slotId or entry.def.id
            self.log:write("pass:" .. label, label .. " pass-through failed: " .. tostring(reason))
        end
    elseif entry.passEve and ((entry.passState and (entry.passState.flagsApplied == true) == solid)
        or (now and now >= (entry.nextPassRefresh or 0))) then
        if now then entry.nextPassRefresh = now + refreshDelay end
        Actor.passThrough(entry.actor, eve, true, entry.passState, solid)
    end
    if wanted and Actor.valid(entry.actor) then
        local ownAddr = entry.addr or Actor.address(entry.actor)
        if ownAddr then
            local peers = entry.peerIgnored or {}
            entry.peerIgnored = peers
            for _, other in pairs(self.entries) do
                if other ~= entry and Actor.valid(other.actor) then
                    local otherAddr = other.addr or Actor.address(other.actor)
                    if otherAddr and otherAddr ~= ownAddr and not peers[otherAddr] then
                        if Actor.ignorePeer(entry.actor, other.actor, true) then
                            peers[otherAddr] = other.actor
                            other.peerIgnored = other.peerIgnored or {}
                            other.peerIgnored[ownAddr] = entry.actor
                        end
                    end
                end
            end
        end
    end
end

function Companions:retire(entry, object, worldKey, reason)
    if not owns(object, entry.uid, worldKey, entry.spawnProof) then return false end
    self.nextImpactCheck = nil
    Actor.stopMove(object)
    Actor.stop(object, reason)
    self:restoreAppearance(entry)
    self:releasePassThrough(entry)
    local restored = self:restoreSpeed(entry)
    Actor.forgetController(object)
    if (restored or not Actor.valid(object)) then
        self.native:unmark(object, entry.uid)
        if Actor.destroy(object, self.env) then return true end
        if entry.uid and entry.tribe then self.native:mark(object, entry.uid, entry.tribe) end
    end
    Actor.visibility(object, true, self.env)
    local id = entry.slotId or entry.def.id
    -- A late arrival uses its own key so it cannot replace a companion's pending cleanup.
    self.cleanup[entry.cleanupKey or id] = {actor = object, uid = entry.uid, tribe = entry.tribe,
        worldKey = worldKey, proof = entry.spawnProof, nextAt = self.clock() + 2}
    self.log:write("cleanup:" .. id, "Could not destroy " .. id .. "; cleanup pending")
    return false
end

function Companions:retryCleanup(ctx, now)
    for id, pending in pairs(self.cleanup) do
        if pending.worldKey ~= ctx.worldKey or not owns(pending.actor, pending.uid, ctx.worldKey, pending.proof) then
            self.cleanup[id] = nil
        elseif now >= pending.nextAt then
            pending.nextAt = now + 2
            if not self.speedRestores[pending.uid] then
                pending.tries = (pending.tries or 0) + 1
                self.native:unmark(pending.actor, pending.uid)
                if Actor.destroy(pending.actor, self.env) then
                    self.cleanup[id] = nil
                elseif pending.tries >= 5 then
                    Actor.visibility(pending.actor, true, self.env)
                    self.cleanup[id] = nil
                    self.log:write("cleanup_abandoned:" .. id, "Released un-destroyable actor for " .. id)
                elseif pending.uid and pending.tribe then
                    self.native:mark(pending.actor, pending.uid, pending.tribe)
                end
            end
        end
    end
end

function Companions:retireWorldSpawns(list, worldKey, reason)
    if not list then return 0 end
    local removed = 0
    for i = #list, 1, -1 do
        local item = list[i]
        table.remove(list, i)
        if item and item.actor and worldKey then
            local stand = {def = {id = WORLD_SPAWN}, uid = item.uid, tribe = item.tribe, cleanupKey = item.uid}
            if owns(item.actor, item.uid, worldKey) then
                self:retire(stand, item.actor, worldKey, reason)
                removed = removed + 1
            end
        end
    end
    return removed
end

function Companions:pruneWorldSpawns(worldKey)
    if #self.worldSpawns == 0 then return end
    local changed = false
    for i = #self.worldSpawns, 1, -1 do
        local item = self.worldSpawns[i]
        if not item or not owns(item.actor, item.uid, worldKey) then
            table.remove(self.worldSpawns, i)
            changed = true
        end
    end
    if changed then self.statusDirty = true end
end

function Companions:pickGuestSlot()
    local blockedSpeed = {}
    for _, pending in pairs(self.speedRestores) do
        if pending.id then blockedSpeed[pending.id] = true end
    end
    for _, slot in ipairs(GUEST_SLOTS) do
        if not self.entries[slot] and not self.cleanup[slot] and not blockedSpeed[slot] then
            return slot
        end
    end
    local oldestSlot, oldestOrder
    for _, slot in ipairs(GUEST_SLOTS) do
        local entry = self.entries[slot]
        local ord = entry and entry.order or math.huge
        if not oldestOrder or ord < oldestOrder then
            oldestSlot, oldestOrder = slot, ord
        end
    end
    return oldestSlot or GUEST
end

function Companions:beginSpawn(id, ctx, form, internal, guestRow, guestRole)
    local role = guestRow and (guestRole or "ally") or nil
    local worldSpawn = role == "enemy" or role == "wild"
    local guestIndex = GUEST_INDEX[id] or 1
    local settings = not guestRow and Config.companion(self.config, id) or nil
    local def = guestRow and {
        id = worldSpawn and WORLD_SPAWN or GUEST,
        characterRow = guestRow,
        characterId = CodexRows[guestRow],
        classPath = "/Script/SB.SBCharacter",
        slotAngle = worldSpawn and 0 or (GUEST_ANGLES[guestIndex] or GUEST_ANGLE),
        slotRadius = Follow.radius("far", (guestIndex - 1) % 3),
    } or Roster.select(id, form or (internal and self.forms[id]) or settings.form)
    local entry = not worldSpawn and self.entries[id] or nil
    if entry and Actor.valid(entry.actor) then return nil, "already_active" end
    if not worldSpawn and self.cleanup[id] then return nil, "busy" end
    if not worldSpawn then
        for _, pending in pairs(self.speedRestores) do
            if pending.id == id then return nil, "busy" end
        end
    end
    local move = Actor.call(ctx.pawn, "GetMovementComponent")
    if Actor.call(move, "IsMovingOnGround") ~= true then return nil, "not_grounded" end
    local times = {}
    local classChecked = false
    local available = guestRow ~= nil or timed(self, times, "class", function()
        if def.dlc then
            classChecked = true
            return self:resolveDlc(def)
        end
        if def.classUnconfirmed then
            classChecked = true
            if self.native:resolveClass(def, false) ~= nil then return true end
            return self.env.LoadAsset ~= nil
        end
        return true -- The native create path loads characters asynchronously by table ID.
    end)
    if not available then
        local code = def.dlc and "dlc_unavailable" or "form_unavailable"
        self:spawnLog(def, times, code)
        return nil, code
    end
    self.native:resolveNavigation()
    local skills
    if guestRow then
        skills = {}
    elseif not self.skills.task or self.skills.task.key == def.characterRow then
        self.auditStepped = true
        skills = timed(self, times, "skills", self.skills.prepare, self.skills, def)
    end
    local projectionStart = self.clock()
    local point, rotation, _, placementReason
    if worldSpawn then
        point, rotation, _, placementReason = self.native:frontPlacement(def, ctx)
    else
        point, rotation, _, placementReason = self.native:placement(def, ctx, false)
    end
    times[#times + 1] = ("projection=%.2fms"):format((self.clock() - projectionStart) * 1000)
    if placementReason == "pending" then return nil, "pending" end
    if not point then self:spawnLog(def, times, "no_ground"); return nil, "no_ground" end
    if worldSpawn then
        self.serial = self.serial + 1
        entry = {
            slotId = WORLD_SPAWN, def = def, uid = self.session .. "-" .. self.serial, settings = GUEST_SETTINGS,
            state = "spawning", tribe = role == "enemy" and "Monster" or nil,
            follow = Follow.new(), followSlot = 0, moveRequests = 0,
        }
    else
        entry = self:entry(id, nil, def.form, nil, guestRow and def)
    end
    local skipWatchLookup = classChecked and self.native.classes[def.classPath] ~= true
    local candidates = timed(self, times, "watch", self.native.watchSpawn, self.native, def, point, skipWatchLookup)
    if not candidates then
        if not worldSpawn then self.entries[id], self.statusDirty = nil, true end
        self:spawnLog(def, times, "spawn_failed")
        return nil, "spawn_failed"
    end
    local overridden, detail, tribeMeta = true, nil, nil
    if role ~= "wild" then
        local before = self.clock()
        overridden, detail, tribeMeta = self.tribe:begin(def, entry.tribe, settings)
        times[#times + 1] = ("tribe_override=%.2fms"):format((self.clock() - before) * 1000)
    end
    if not overridden then
        self.native:finishSpawn(def, candidates)
        if not worldSpawn then self.entries[id], self.statusDirty = nil, true end
        self:spawnLog(def, times, "tribe_failed")
        return nil, "tribe_failed", {detail = tostring(detail)}
    end
    entry.expectedActorType = detail
    local spawn = {
        entry = entry, point = point, started = self.clock(), worldKey = ctx.worldKey, times = times,
        savedForm = form or (internal and self.forms[id]) or nil, candidates = candidates,
        originalTribe = tribeMeta and tribeMeta.originalTribe or nil,
        stances = tribeMeta and tribeMeta.stances or nil,
        role = role,
    }
    if not timed(self, times, "request", self.native.request, self.native, def, ctx, point, rotation) then
        local _, code, data = self:abortSpawn(spawn, "spawn_failed")
        if not worldSpawn then self.entries[id], self.statusDirty = nil, true end
        self:spawnLog(def, times, code)
        return nil, code, data
    end
    entry.skills, entry.auditPending = skills or {}, skills == nil
    if not worldSpawn then self:transition(entry, "spawning") end
    return spawn
end

function Companions:claim(spawn, ctx, candidates, fallback, late)
    if candidates.overflow then return nil end
    local best, bestDistance, bestAddress
    local def = spawn.entry.def
    local codexSpawn = def.id == GUEST or def.id == WORLD_SPAWN
    local registered = {}
    for _, entry in pairs(self.entries) do
        local addr = Actor.address(entry.actor)
        if addr then registered[addr] = true end
    end
    for _, item in ipairs(self.worldSpawns) do
        local addr = Actor.address(item.actor)
        if addr then registered[addr] = true end
    end
    for _, pending in pairs(self.cleanup) do
        local addr = Actor.address(pending.actor)
        if addr then registered[addr] = true end
    end
    local pawnAddress = Actor.address(ctx.pawn)
    if pawnAddress then registered[pawnAddress] = true end
    local first, last, step = 1, #candidates, 1
    if codexSpawn then first, last, step = last, first, -1 end
    -- Guests are arbitrary characters: their first spawn may load assets and play an
    -- entrance, so allow a wider radius and only take one that already carries our tribe.
    local unhookedScan = fallback and not late and spawn.candidates and spawn.candidates.unhooked == true
    local radius2 = codexSpawn and 500^2 or unhookedScan and 350^2 or (fallback or late) and 150^2 or 450^2
    local checkStance = codexSpawn and not fallback and not late
    for i = first, last, step do
        local object = candidates[i]
        local addr = Actor.address(object)
        if addr and not registered[addr] and Actor.inWorld(object, ctx) and not Actor.hidden(object)
            and not Actor.taggedUid(object) and Actor.matchesCharacter(object, def, spawn.stances, checkStance) then
            local pos = Actor.position(object)
            local distance = pos and Actor.distance2(pos, spawn.point)
            if distance and distance <= radius2 then
                local tribe = Actor.tribe(object)
                local tribeOk
                if spawn.role == "wild" then
                    tribeOk = true
                elseif late then
                    tribeOk = tribe == spawn.entry.tribe or (spawn.originalTribe ~= nil and tribe == spawn.originalTribe)
                elseif fallback or codexSpawn then
                    tribeOk = tribe == spawn.entry.tribe
                else
                    tribeOk = true
                end
                if tribeOk then
                    if codexSpawn then return object end
                    -- Pool reuse or late watch requires a single unambiguous actor at the requested spot.
                    if (fallback or late) and best and bestAddress ~= addr then return nil end
                    if not bestDistance or distance < bestDistance then
                        best, bestDistance, bestAddress = object, distance, addr
                    end
                elseif def.characterRow and tribe == "Monster" then
                    self.hostilePeers[def.characterRow], self.nextImpactCheck = object, nil
                end
            elseif def.characterRow and pos and Actor.tribe(object) == "Monster" then
                self.hostilePeers[def.characterRow], self.nextImpactCheck = object, nil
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
    local codexSpawn = def.id == GUEST or def.id == WORLD_SPAWN
    local worldSpawn = def.id == WORLD_SPAWN
    local guest = def.id == GUEST
    local age = now - spawn.started
    local limit = codexSpawn and GUEST_CLAIM_SECONDS or 2
    if ctx and ctx.worldKey ~= spawn.worldKey then
        return self:abortSpawn(spawn, "world_changed")
    end
    if not ctx or state == "paused" then
        if interrupted then
            if age >= limit + LATE_WATCH_SECONDS then return self:abortSpawn(spawn, "spawn_timeout") end
            return nil
        end
        if age >= limit then
            local restored, reason = self:restoreTribe()
            if not restored then
                self.native:finishSpawn(def, spawn.candidates)
                return false, "tribe_failed", {detail = tostring(reason)}
            end
            if codexSpawn then self.native:finishSpawn(def, spawn.candidates) end
            return false, "spawn_timeout", {observed = #spawn.candidates, row = def.characterRow}
        end
        return nil
    end
    if age >= 0.4 then
        local object, source
        if spawn.candidates and #spawn.candidates > 0 then
            object = timed(self, times, "claim_notify", self.claim, self, spawn, ctx, spawn.candidates)
            if object then source = "notify" end
        end
        local unhooked = spawn.candidates and spawn.candidates.unhooked == true
        local needEarlyScan = unhooked and not spawn.earlyScanned and age >= 0.5
        local needLateScan = not spawn.scanned and age >= 1.5
        if not codexSpawn and not object and not interrupted and state == "playable"
            and age < 2 and (needEarlyScan or needLateScan) then
            if needLateScan then spawn.scanned = true else spawn.earlyScanned = true end
            object = timed(self, times, "claim_scan", function()
                return self:claim(spawn, ctx, self.native:scan(def) or {}, true)
            end)
            if object then source = "scan" end
        end
        if object then
            entry.spawnProof = true
            times[#times + 1] = "identity=" .. source
            if def.dlc or def.classUnconfirmed then
                self.native.classes[def.classPath] = true
                if def.dlc then
                    self.dlcRetryAt = nil
                    if self.dlcAvailable ~= true then self.dlcAvailable, self.featuresDirty = true, true end
                end
            end
            self.native:finishSpawn(def, spawn.candidates)
            local restored, detail = timed(self, times, "tribe_restore", self.restoreTribe, self)
            if codexSpawn and spawn.role ~= "wild" and Actor.tribe(object) ~= entry.tribe then
                return false, "tribe_failed", {detail = tostring(detail or "spawn_tribe_mismatch")}
            end
            if not restored or interrupted or state ~= "playable" or age >= limit then
                local cleaned = self:retire(entry, object, ctx.worldKey, "SC interrupted")
                if not restored then return false, "tribe_failed", {detail = tostring(detail), cleanup = cleaned} end
                return false, interrupted and "world_changed" or age >= limit and "spawn_timeout" or "not_playable", {cleanup = cleaned}
            end
            if worldSpawn then
                local actualTribe = Actor.tribe(object)
                local worldUid = "world-" .. entry.uid
                local marked, reason = timed(self, times, "tag_tribe", self.native.mark, self.native,
                    object, worldUid, actualTribe)
                if not marked then
                    local cleaned = self:retire(entry, object, ctx.worldKey, "SC world summon failed")
                    return false, "tribe_failed", {detail = tostring(reason), cleanup = cleaned}
                end
                if spawn.role == "enemy" then
                    Actor.invoke(object, "Event_ChangeBattleState", true)
                end
                self:pruneWorldSpawns(ctx.worldKey)
                while #self.worldSpawns >= WORLD_SPAWN_LIMIT do
                    self:retireWorldSpawns({table.remove(self.worldSpawns, 1)}, ctx.worldKey, "SC world cap")
                end
                self.worldSpawns[#self.worldSpawns + 1] = {
                    uid = worldUid, actor = object, row = def.characterRow, role = spawn.role,
                    tribe = actualTribe, worldKey = ctx.worldKey,
                }
                self.statusDirty, self.nextImpactCheck = true, nil
                return true, "ok", {row = def.characterRow, role = spawn.role, count = #self.worldSpawns}
            end
            entry.actor, entry.claimedAt, self.nextImpactCheck = object, now, nil
            self:syncOwnedAddresses()
            local marked, reason = timed(self, times, "tag_tribe", self.native.mark, self.native,
                object, entry.uid, entry.tribe)
            if marked then
                entry.spawnProof = nil
                self.native:rememberSpawn(spawn.candidates, object)
                timed(self, times, "run_speed", self.captureSpeed, self, entry)
                self:syncAppearance(entry)
                if guest then
                    entry.guestTree, entry.combatReason = timed(self, times, "guest_tree",
                        self.resolveGuestTree, self, def, object)
                    if spawn.restoreFight ~= nil then
                        entry.requested = entry.guestTree ~= nil and spawn.restoreFight == true
                    else
                        entry.requested = entry.guestTree ~= nil
                    end
                elseif def.boss and self.config.native_ai ~= false and self.config.disable_grabs == false then
                    entry.nativeTree = timed(self, times, "boss_tree", self.resolveGuestTree, self, def, object)
                end
                local mode = self:wantedTree(entry, entry.requested, now)
                marked, reason = timed(self, times, "tree", self.install, self, entry, mode)
            end
            if not marked then
                local cleaned = self:retire(entry, object, ctx.worldKey, "SC summon failed")
                entry.actor = nil
                self:syncOwnedAddresses()
                return false, "tree_failed", {detail = tostring(reason), cleanup = cleaned}
            end
            if guest then
                self:transition(entry, "following")
                return true, "ok", {id = entry.slotId, row = def.characterRow, role = "ally"}
            end
            self:markActive(def.id, true)
            self.autoRetries[def.id] = nil
            if self.forms[def.id] ~= spawn.savedForm then
                self.forms[def.id], self.dirty = spawn.savedForm, true
            end
            if spawn.restoreHold then entry.holding = true end
            self:transition(entry, entry.holding and "holding" or "following")
            local passive = #entry.skills == 0 and not entry.nativeTree
            return true, passive and not entry.auditPending and "passive_only" or "ok", {uid = entry.uid, form = def.form, auditPending = entry.auditPending,
                tribeMode = entry.tribeMode, expectedActorType = entry.expectedActorType,
                stance = passive and not entry.auditPending and "passive" or entry.requested}
        end
    end
    if age >= limit then
        -- Guests watch every character class, so a late notice cannot identify one safely.
        if codexSpawn or interrupted then return self:abortSpawn(spawn, "spawn_timeout") end
        if (def.dlc or def.classUnconfirmed) and self.native:resolveClass(def, false) == nil then
            self.native:finishSpawn(def, spawn.candidates)
            local restored, reason = self:restoreTribe()
            if not restored then return false, "tribe_failed", {detail = tostring(reason)} end
            if def.dlc then
                self.dlcRetryAt = now + 30
                if self.dlcAvailable ~= false then self.dlcAvailable, self.featuresDirty = false, true end
                return false, "dlc_unavailable"
            end
            return false, "form_unavailable"
        end
        local sample = spawn.candidates[1]
        local diag = ""
        if sample then
            local pos = Actor.position(sample)
            local dist = pos and math.floor(math.sqrt(Actor.distance2(pos, spawn.point))) or -1
            diag = string.format(" sample_tribe=%s hidden=%s dist=%d story=%s",
                tostring(Actor.tribe(sample)), tostring(Actor.hidden(sample)), dist, tostring(Actor.hasStoryTag(sample)))
        end
        self.log:write(nil, string.format("No verified spawn row=%s observed=%d overflow=%s%s",
            def.characterRow, #spawn.candidates, tostring(spawn.candidates.overflow == true), diag))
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
-- the watch window. A newer summon of the same companion takes over later arrivals.
function Companions:watchLateArrivals(ctx, now)
    local spawns = self.lateSpawns
    for i = #spawns, 1, -1 do
        local spawn = spawns[i]
        local def = spawn.entry.def
        local slotId = spawn.entry.slotId or def.id
        local superseded = self.spawn and (self.spawn.entry.slotId or self.spawn.entry.def.id) == slotId
        local moved = ctx and ctx.worldKey ~= spawn.worldKey
        local ended, retired = superseded or moved or now >= spawn.lateUntil, false
        if not ended and ctx and spawn.candidates and #spawn.candidates > 0 then
            local object = self:claim(spawn, ctx, spawn.candidates, false, true)
            if object then
                local stand = {slotId = slotId, def = def, uid = spawn.entry.uid, spawnProof = true,
                    cleanupKey = slotId .. "@" .. spawn.entry.uid}
                local removed = self:retire(stand, object, ctx.worldKey, "SC late arrival")
                self.log:write("late:" .. slotId, slotId .. " arrived after its summon timed out; "
                    .. (removed and "removed" or "removal pending"), spawn.entry.uid)
                ended, retired = true, removed
            end
        end
        if ended then
            self.native:finishSpawn(def, spawn.candidates)
            table.remove(spawns, i)
            if retired then self:resumeAutomatic(slotId, now) end
        end
    end
end

-- An automatic return blocked by an unconfirmed summon is retried once that summon is
-- settled, at most AUTO_RETRY_LIMIT times until a summon of this companion succeeds.
function Companions:resumeAutomatic(id, now)
    local entry = self.entries[id]
    if isGuestSlot(id) or not self.active[id] or not entry or entry.actor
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
    if reason ~= "recall" and self.job and not self.job.internal then return false, "pending" end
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
    if code == "pending" then entry.nextWarpAttempt = nil end
    if not ok then return false, code end
    entry.nextWarpAttempt = nil
    local label = entry.slotId or entry.def.id
    self.log:write("teleport:" .. label, label .. " teleported (" .. reason .. ", "
        .. (offscreen and "off screen" or "beside EVE") .. ", placement " .. placementMs .. " ms)", reason .. ":" .. now)
    if entry.def.id ~= GUEST and reason ~= "recall" then self:recordEvent(entry.def.id, "recall", "ok") end
    return true, "ok"
end

function Companions:toggleHold(id)
    local entries, holding = {}, false
    for _, member in ipairs(id and {id} or Roster.order) do
        local entry = self.entries[member]
        if entry and owns(entry.actor, entry.uid, self.worldKey) then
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
            -- Cancel a chase as well as our follow path. Let an authored attack
            -- finish before the supervisor switches the companion to guard duty.
            local status = holding and Actor.moveStatus(entry.actor)
            local needsStop = holding and (entry.follow.request or status == 3) and status ~= 0
            if needsStop and Actor.runningSkill(entry.actor) == true then
                entry.holdStopPending = true
            elseif needsStop then
                local stopped, reason = Actor.stopMove(entry.actor)
                if not stopped then
                    self.log:write("hold:" .. entry.def.id, "Could not stop follow path: " .. tostring(reason))
                    code = "not_playable"
                    failure = code
                end
            end
            if code == "ok" then
                entry.holding = holding or nil
                if not holding then entry.holdStopPending, entry.holdStopRetryAt = nil, nil end
                entry.follow:resetMotion()
                if not entry.hidden then self:transition(entry, holding and "holding" or "following") end
            end
            self:recordEvent(entry.def.id, action, code)
        end
    end
    return failure == nil, failure or "ok", failure == nil and {holding = holding} or nil
end

function Companions:act(cmd, id, args, ctx, now)
    if id == GUEST_MISSING then return false, "not_active" end
    local entry = self.entries[id]
    if entry and Actor.valid(entry.actor) and not owns(entry.actor, entry.uid, ctx.worldKey) then
        if Actor.hasStoryTag(entry.actor) then
            self:deactivate(id)
            self:syncOwnedAddresses()
            return false, "not_active"
        elseif cmd == "dismiss" then
            self:disownPooled(entry)
            self:deactivate(id)
            self:syncOwnedAddresses()
            return false, "not_active"
        else
            local cutsceneReset = entry.hidden or self.state == "cinematic"
                or (self.recentCinematicUntil ~= nil and now < self.recentCinematicUntil)
            self:disownPooled(entry)
            self:lose(entry, now, false, not cutsceneReset)
            return false, "not_active"
        end
    end
    if cmd == "dismiss" then
        if not entry and not self.active[id] then return false, "not_active" end
        if entry then
            local restored, detail = self:restoreSpeed(entry)
            if not restored and Actor.valid(entry.actor) then
                return false, "speed_failed", {detail = tostring(detail)}
            end
        end
        if entry and Actor.valid(entry.actor) then
            self:restoreAppearance(entry)
            self:releasePassThrough(entry)
            Actor.stopMove(entry.actor)
            entry.follow:resetMotion()
            Actor.stop(entry.actor, "SC dismiss")
            self.native:unmark(entry.actor, entry.uid)
            if not Actor.destroy(entry.actor, self.env) then
                self.native:mark(entry.actor, entry.uid, entry.tribe)
                entry.installed, entry.installedSense = nil, nil
                return false, "dismiss_failed"
            end
        end
        if entry then Actor.forgetController(entry.actor) end
        self.nextImpactCheck = nil
        self:deactivate(id)
        self:syncOwnedAddresses()
        self.log:write("state:" .. id, id .. " dismissed", "dismissed")
        return true, "ok"
    end
    if not entry or not Actor.valid(entry.actor) then return false, "not_active" end
    if cmd == "recall" then return self:warp(entry, ctx, now, "recall", false) end
    if cmd == "set_guest_combat" then
        if not entry.guestTree then return false, "guest_follow_only" end
        -- The survey may need to keep the guest passive while a warp is pending.
        entry.nativeCooldownUntil = nil
        entry.def.canSense = args.fight == true and not entry.follow:isRegrouping()
        if args.fight then
            self:watchBattle()
            if entry.installed == "passive" then self:install(entry, "passive") end
        elseif entry.installed == "native" or entry.installed == "passive" then
            local ok, detail = self:install(entry, "passive")
            if not ok then return false, "tree_failed", {detail = detail} end
        end
        entry.requested, self.statusDirty = args.fight, true
        return true, "ok", {fight = args.fight, id = id}
    end
    if #entry.skills == 0 and not entry.nativeTree and args.stance ~= "passive" then
        local skills = self.skills:prepare(entry.def)
        if not skills then return false, "pending" end
        entry.skills = skills
        if #skills == 0 then return false, "passive_only" end
    end
    entry.nativeCooldownUntil, entry.vetoCooldownUntil, entry.vetoEvePos = nil, nil, nil
    local mode = self:wantedTree(entry, args.stance, now)
    local ok, detail = true
    if not entry.follow:isRegrouping() then ok, detail = self:install(entry, mode) end
    if not ok then
        -- The old graph is still intact on a readback failure. On an engine
        -- install failure, the next survey can recover the selected stance.
        entry.installed, entry.installedSense = nil, nil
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
function Companions:saveDiskConfig(mutator)
    if self.fs ~= Fs or type(mutator) ~= "function" then return end
    self.pendingConfigMutators = self.pendingConfigMutators or {}
    self.pendingConfigMutators[#self.pendingConfigMutators + 1] = mutator
end

function Companions:cycleStance(ctx, now)
    local current = self.config.default_stance or "retaliate"
    for _, id in ipairs(Roster.order) do
        local entry = self.entries[id]
        if entry and owns(entry.actor, entry.uid, self.worldKey) and STANCE[entry.requested] then
            current = entry.requested
            break
        end
    end
    local nextStance = STANCE_CYCLE[current] or "retaliate"
    self.config.default_stance = nextStance
    if type(self.config.companions) == "table" then
        for _, id in ipairs(Roster.order) do
            if type(self.config.companions[id]) == "table" then
                self.config.companions[id].stance = nextStance
            end
        end
    end
    for _, id in ipairs(Roster.order) do
        local entry = self.entries[id]
        if entry and owns(entry.actor, entry.uid, ctx.worldKey) then
            if entry.auditPending then
                entry.requested = nextStance
                if self.stances[id] ~= nextStance then self.stances[id], self.dirty = nextStance, true end
            else
                self:act("set_stance", id, {id = id, stance = nextStance}, ctx, now)
            end
        elseif self.stances[id] ~= nil and self.stances[id] ~= nextStance then
            self.stances[id], self.dirty = nextStance, true
        end
    end
    self:saveDiskConfig(function(parsed)
        parsed.default_stance = nextStance
        if type(parsed.companions) == "table" then
            for _, id in ipairs(Roster.order) do
                if type(parsed.companions[id]) == "table" then parsed.companions[id].stance = nextStance end
            end
        end
    end)
    self:recordEvent("all", "stance_" .. nextStance, "ok")
    self.statusDirty = true
    return true, "ok", {stance = nextStance}
end

function Companions:togglePassThrough(ctx, now)
    local enabled = not (self.config.pass_through ~= false)
    self.config.pass_through = enabled
    if ctx and Actor.valid(ctx.pawn) then
        for _, entry in pairs(self.entries) do
            if entry.actor and owns(entry.actor, entry.uid, ctx.worldKey) then
                self:ensurePassThrough(entry, ctx.pawn, now)
            end
        end
    end
    self:saveDiskConfig(function(parsed) parsed.pass_through = enabled end)
    self:recordEvent("all", enabled and "pass_on" or "pass_off", "ok")
    self.statusDirty, self.featuresDirty = true, true
    return true, "ok", {pass_through = enabled}
end

function Companions:clearCodex(ctx, now)
    self:pruneWorldSpawns(ctx.worldKey)
    local count = #self.worldSpawns
    if count > 0 then
        self:retireWorldSpawns(self.worldSpawns, ctx.worldKey, "SC clear codex")
        self.worldSpawns = {}
        self.statusDirty = true
    end
    local dismissedGuests = 0
    for _, slot in ipairs(GUEST_SLOTS) do
        if self.entries[slot] then
            local ok = self:act("dismiss", slot, {}, ctx, now)
            if ok then dismissedGuests = dismissedGuests + 1 end
        end
    end
    local cleared = count + dismissedGuests
    self:recordEvent("codex", "codex_clear", cleared > 0 and "ok" or "not_active")
    if cleared == 0 then return false, "not_active" end
    return true, "ok", {cleared = cleared}
end

function Companions:prepareUnload()
    -- A late-arrival watch must finish first so nothing it would retire is left behind.
    if self.job or self.interruptedSpawn or self.recovery or #self.lateSpawns > 0 then
        return reply(false, "busy")
    end
    if self.state ~= "playable" or not self.contextReady then
        for _, entry in pairs(self.entries) do
            if Actor.valid(entry.actor) then return reply(false, "not_playable") end
        end
        for _, item in ipairs(self.worldSpawns) do
            if Actor.valid(item.actor) then return reply(false, "not_playable") end
        end
    end
    self.suspended, self.statusDirty, self.featuresDirty = true, true, true
    for _, entry in pairs(self.entries) do
        if entry.actor then self:retire(entry, entry.actor, self.worldKey, "SC unload") end
    end
    self:retireWorldSpawns(self.worldSpawns, self.worldKey, "SC unload")
    self.entries, self.worldSpawns, self.keyQueue, self.ownedByAddress, self.unitBattleEvents = {}, {}, {}, {}, {}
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
    local jobArgs = args
    if name == "summon_last_codex" then
        for _ in pairs(args) do return reject("invalid_args") end
        if not self.lastCodex then
            self:recordEvent("codex", "summon", "codex_empty")
            return reply(false, "codex_empty")
        end
        single = "summon"
        local role = self.lastCodex.role or "ally"
        jobArgs = {row = self.lastCodex.row, role = role, codexNotice = true}
        ids = {(role == "enemy" or role == "wild") and GUEST or self:pickGuestSlot()}
    elseif name == "clear_codex" or name == "cycle_stance" or name == "toggle_pass_through" then
        for _ in pairs(args) do return reject("invalid_args") end
        ids = {"all"}
    elseif name == "refresh_appearance" then
        for key in pairs(args) do
            if key ~= "id" then return reject("invalid_args") end
        end
        if args.id ~= nil and (type(args.id) ~= "string" or not Roster.select(args.id)) then
            return reject("invalid_id")
        end
        if self.state ~= "playable" or not self.worldKey or not self.contextReady then return reject("not_playable") end
        if self.job or self.interruptedSpawn then return reject("busy") end
        local targets = args.id and {args.id} or ALL_SLOTS
        local snapshots = {}
        ids = {}
        for _, slot in ipairs(targets) do
            local entry = self.entries[slot]
            if entry and owns(entry.actor, entry.uid, self.worldKey) then
                ids[#ids + 1] = slot
                snapshots[slot] = {
                    form = entry.def.form,
                    savedForm = self.forms[slot],
                    wasActive = self.active[slot] == true,
                    holding = entry.holding,
                    guestRow = isGuestSlot(slot) and entry.def.characterRow or nil,
                    restoreFight = isGuestSlot(slot) and entry.requested or nil,
                }
            end
        end
        if #ids == 0 then return reject("not_active") end
        jobArgs = {id = args.id, snapshots = snapshots}
    elseif guestCommand then
        if name == "summon_guest" then
            for key in pairs(args) do
                if key ~= "row" and key ~= "role" then return reject("invalid_args") end
            end
            if type(args.row) ~= "string" or not CodexRows[args.row] then return reject("invalid_row") end
            if args.role ~= nil and (type(args.role) ~= "string" or not CODEX_ROLES[args.role]) then
                return reject("invalid_args")
            end
            local role = args.role or "ally"
            self.lastCodex = {row = args.row, role = role}
            ids = {(role == "enemy" or role == "wild") and GUEST or self:pickGuestSlot()}
        elseif name == "set_guest_combat" then
            for key in pairs(args) do
                if key ~= "fight" and key ~= "id" then return reject("invalid_args") end
            end
            if type(args.fight) ~= "boolean" then return reject("invalid_args") end
            if args.id ~= nil then
                if type(args.id) ~= "string" or not GUEST_INDEX[args.id] then return reject("invalid_args") end
                ids = {args.id}
            else
                ids = {}
                for _, slot in ipairs(GUEST_SLOTS) do
                    local g = self.entries[slot]
                    if g and g.guestTree ~= nil then ids[#ids + 1] = slot end
                end
                if #ids == 0 then
                    for _, slot in ipairs(GUEST_SLOTS) do
                        if self.entries[slot] then ids = {slot}; break end
                    end
                end
                if #ids == 0 then ids = {GUEST} end
            end
        else
            local keyCount = 0
            for key in pairs(args) do
                keyCount = keyCount + 1
                if keyCount > 1 or (key ~= "id" and key ~= "row") then return reject("invalid_args") end
            end
            if args.id ~= nil then
                if type(args.id) ~= "string" or not GUEST_INDEX[args.id] then return reject("invalid_args") end
                ids = {args.id}
            elseif args.row ~= nil then
                if type(args.row) ~= "string" or not CodexRows[args.row] then return reject("invalid_row") end
                ids = {}
                for _, slot in ipairs(GUEST_SLOTS) do
                    local g = self.entries[slot]
                    if g and g.def.characterRow == args.row then ids[#ids + 1] = slot end
                end
                if #ids == 0 then ids = {GUEST_MISSING} end
            else
                local newestSlot, newestOrder
                for _, slot in ipairs(GUEST_SLOTS) do
                    local g = self.entries[slot]
                    if g and (not newestOrder or (g.order or 0) > newestOrder) then
                        newestSlot, newestOrder = slot, g.order or 0
                    end
                end
                ids = {newestSlot or GUEST}
            end
        end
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
    local job = self:newJob(single, ids, jobArgs, self.clock())
    return function()
        if not job.done then return nil end
        -- Normally the receipt follows the saved squad. A failing save keeps retrying in
        -- the background and must not hold the receipt, which would stall later commands.
        if self.dirty and self.clock() < job.doneAt + PERSIST_WAIT_SECONDS then return nil end
        if name == "refresh_appearance" then
            local okCount = 0
            for _, item in ipairs(job.results) do
                if item.ok then okCount = okCount + 1 end
            end
            if args.id ~= nil then
                local result = job.results[1]
                local payload = {refreshed = okCount}
                if type(result.data) == "table" then
                    for k, v in pairs(result.data) do payload[k] = v end
                end
                return reply(result.ok, result.code, payload)
            end
            return reply(job.failure == nil, job.failure or "ok", {results = job.results, refreshed = okCount})
        end
        if not BATCH[name] then
            local result = job.results[1]
            if job.failure then
                for _, item in ipairs(job.results) do
                    if not item.ok then result = item; break end
                end
            end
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
    local guestSlot = isGuestSlot(id)
    job.results[#job.results + 1] = {id = id, ok = ok, code = code, data = data}
    if job.args and job.args.codexNotice and not job.noticed then
        self:recordEvent("codex", "summon", ok and "ok" or code)
        job.noticed = true
    elseif not guestSlot and EVENT_COMMAND[job.cmd] and not (data and data.skipped) and (job.cmd ~= "hold" or not job.noticed) then
        self:recordEvent(id, job.revive and "revive" or job.cmd, ok and "ok" or code)
        job.noticed = true
    end
    if job.internal and code ~= "ok" then
        self.log:write("job:" .. job.cmd .. ":" .. id, job.cmd .. " " .. id .. " " .. code)
    end
    if not ok then
        job.failure = job.failure or code
        if (job.cmd == "summon" or job.cmd == "refresh_appearance") and code ~= "already_active" then
            local snap = job.cmd == "refresh_appearance" and job.args and job.args.snapshots and job.args.snapshots[id]
            local retry = code == "not_grounded" or code == "no_ground" or code == "not_playable" or code == "busy"
            if snap and snap.wasActive and not guestSlot then
                self:markActive(id, true)
                if self.forms[id] ~= snap.savedForm then
                    self.forms[id], self.dirty = snap.savedForm, true
                end
            elseif snap and snap.guestRow and guestSlot and not self.entries[id] then
                local guestIndex = GUEST_INDEX[id] or 1
                local restored = self:entry(id, nil, nil, nil, {
                    id = GUEST, characterRow = snap.guestRow, characterId = CodexRows[snap.guestRow],
                    classPath = "/Script/SB.SBCharacter",
                    slotAngle = GUEST_ANGLES[guestIndex] or GUEST_ANGLE,
                    slotRadius = Follow.radius("far", (guestIndex - 1) % 3),
                })
                restored.requested = snap.restoreFight == true
                self:transition(restored, "lost")
                restored.restoreAt = retry and now + 2 or math.huge
            end
            local entry = self.entries[id]
            if self.active[id] then
                if job.revive and retry then
                    job.revive.restoreAt = now + 2
                    self.entries[id], self.statusDirty = job.revive, true
                elseif entry and entry.state == "down" and not job.revive then
                    -- Keep an existing downed companion on her revive timer if a queued
                    -- command or map change aborts before reviving her.
                else
                    entry = entry or self:entry(id, nil, snap and snap.form or nil)
                    self:transition(entry, "lost")
                    entry.restoreAt = retry and now + 2 or math.huge
                end
            elseif guestSlot and (job.internal or snap) and entry and retry then
                self:transition(entry, "lost")
                entry.restoreAt = now + 2
            elseif entry and not entry.actor and not (snap and guestSlot) then
                self.entries[id], self.statusDirty = nil, true
            end
        end
    end
    job.placementSince = nil
    job.dismissedCurrent = nil
    local stepDelay = ((guestSlot and job.cmd ~= "summon" and job.cmd ~= "refresh_appearance")
        or (#job.ids > 1 and code == "already_active")) and 0.05 or 0.3
    job.index, job.nextAt = job.index + 1, now + stepDelay
    if job.index > #job.ids then
        if not guestSlot and EVENT_COMMAND[job.cmd] and not job.noticed then self:recordEvent("all", job.cmd, "not_active") end
        job.done, job.doneAt, self.job = true, now, nil
        if job.internal then self.nextAuto = now + 0.3 end
    end
end

function Companions:finishJobSpawn(ctx, state, now)
    local spawn = self.spawn
    local ok, code, data = self:pollSpawn(spawn, ctx, state, now, false)
    if ok ~= nil then
        self.spawn = nil
        if spawn.lateUntil then
            -- Watch for a late arrival without blocking later commands.
            self.lateSpawns[#self.lateSpawns + 1] = spawn
        elseif code == "spawn_timeout" and spawn.entry.def.id ~= GUEST and spawn.entry.def.id ~= WORLD_SPAWN
            and (not ctx or state == "paused") then
            -- Preserve the remaining check for cleanup after gameplay resumes.
            self.interruptedSpawn = spawn
        end
        self:spawnLog(spawn.entry.def, spawn.times, code)
        self:recordJob(now, ok, code, data)
    end
end

function Companions:advanceJob(ctx, state, now)
    local job = self.job
    if self.spawn then return self:finishJobSpawn(ctx, state, now) end
    if now < job.nextAt then return end
    local id = job.ids[job.index]
    if state ~= "playable" or not ctx then self:recordJob(now, false, "not_playable"); return end
    if job.cmd == "hold" then
        job.noticed = true
        self:recordJob(now, self:toggleHold(job.args.id))
        return
    end
    if job.cmd == "cycle_stance" then
        job.noticed = true
        self:recordJob(now, self:cycleStance(ctx, now))
        return
    end
    if job.cmd == "toggle_pass_through" then
        job.noticed = true
        self:recordJob(now, self:togglePassThrough(ctx, now))
        return
    end
    if job.cmd == "clear_codex" then
        job.noticed = true
        self:recordJob(now, self:clearCodex(ctx, now))
        return
    end
    if job.cmd == "refresh_appearance" then
        local snap = job.args.snapshots and job.args.snapshots[id] or {}
        if self.tribe:hasPending() then
            self:recordJob(now, false, "tribe_failed")
            return
        end
        if not job.dismissedCurrent then
            if self.entries[id] then
                local ok, code, data = self:act("dismiss", id, {}, ctx, now)
                if not ok and code ~= "not_active" then
                    self:recordJob(now, ok, code, data)
                    return
                end
            end
            job.dismissedCurrent = true
        end
        local spawn, code, data = self:beginSpawn(id, ctx, snap.form, true, snap.guestRow, snap.guestRow and "ally" or nil)
        if spawn then
            if snap.restoreFight ~= nil then spawn.restoreFight = snap.restoreFight end
            if snap.holding then spawn.restoreHold = true end
        end
        self.spawn = spawn
        if not spawn and code == "pending" then
            job.placementSince = job.placementSince or now
            if now - job.placementSince >= 1.5 then
                self:recordJob(now, false, "no_ground")
            end
        elseif not spawn then
            self:recordJob(now, false, code, data)
        end
        return
    end
    if job.cmd == "summon" then
        local guestRow = isGuestSlot(id) and job.args.row or nil
        local guestRole = guestRow and (job.args.role or "ally") or nil
        local worldSpawn = guestRole == "enemy" or guestRole == "wild"
        local entry = not worldSpawn and self.entries[id] or nil
        if entry and entry.state == "down" and not job.revive then
            self:recordJob(now, false, "already_active")
            return
        end
        if self.tribe:hasPending() then
            self:recordJob(now, false, "tribe_failed")
            return
        end
        if guestRow and not worldSpawn and entry and not job.internal then
            local ok, code, data = self:act("dismiss", id, {}, ctx, now)
            if not ok then self:recordJob(now, ok, code, data); return end
        end
        local spawn, code, data = self:beginSpawn(id, ctx, job.args.form, job.internal, guestRow, guestRole)
        if spawn and job.args.restoreFight ~= nil then
            spawn.restoreFight = job.args.restoreFight
        end
        self.spawn = spawn
        if not spawn and code == "pending" then
            job.placementSince = job.placementSince or now
            if now - job.placementSince >= 1.5 then
                self:recordJob(now, false, "no_ground")
            end
        elseif not spawn then self:recordJob(now, false, code, data) end
        return
    end
    if #job.ids > 1 and not isGuestSlot(id) and (job.cmd == "dismiss" or job.cmd == "recall")
        and not self.entries[id] and not self.active[id] then
        self:recordJob(now, true, "ok", {skipped = true})
        return
    end
    if #job.ids > 1 and not isGuestSlot(id) and job.cmd == "recall"
        and not Actor.valid(self.entries[id] and self.entries[id].actor) then
        self:recordJob(now, true, "ok", {skipped = true})
        return
    end
    local ok, code, data = self:act(job.cmd, id, job.args, ctx, now)
    if code == "pending" then
        job.placementSince = job.placementSince or now
        if now - job.placementSince >= 1.5 then self:recordJob(now, false, "no_ground") end
    else
        self:recordJob(now, ok, code, data)
    end
end

function Companions:changeWorld(key)
    if self.worldKey and self.worldKey ~= key then
        if self.skills then
            self.skills.task, self.skills.failures, self.skills.retryAt = nil, nil, nil
        end
        for path, asset in pairs(self.treeAssets) do
            if asset == false or not Actor.valid(asset) then self.treeAssets[path] = nil end
        end
    end
    if self.worldKey and key ~= self.worldKey then
        if self.spawn then self:abortSpawn(self.spawn, "world_changed") end
        self:restoreOverrides()
        for id, entry in pairs(self.entries) do
            if isGuestSlot(id) and entry.actor then
                self:retire(entry, entry.actor, self.worldKey, "SC world changed")
            else
                self:restoreAppearance(entry)
                self:releasePassThrough(entry)
                Actor.forgetController(entry.actor)
            end
        end
        self:retireWorldSpawns(self.worldSpawns, self.worldKey, "SC world changed")
        self.worldSpawns, self.hostilePeers = {}, {}
        self.impact:resetWorld()
        if self.job then
            self.spawn = nil
            while self.job do self:recordJob(self.clock(), false, "world_changed") end
        end
        for id, entry in pairs(self.entries) do
            if entry.state ~= "down" then self.entries[id] = nil end
        end
        self.keyQueue, self.ownedByAddress, self.unitBattleEvents = {}, {}, {}
        self.playableSince, self.lastEve, self.lastEveAt, self.inBattle, self.hookBattle = nil, nil, nil, false, false
        self.travelEve, self.recentCinematicUntil = nil, nil
        self.lastEveSkill, self.specialSince, self.normalSince, self.movementWaiting = nil, nil, nil, nil
        self.nextImpactCheck = nil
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
    if recovery.guests then
        for _, guest in ipairs(recovery.guests) do
            self:retire(guest.entry, guest.entry.actor, guest.worldKey, "SC reload")
        end
        recovery.guests, recovery.guest = nil, nil
    elseif recovery.guest then
        local guest = recovery.guest
        self:retire(guest.entry, guest.entry.actor, guest.worldKey, "SC reload")
        recovery.guest = nil
    end
    if recovery.worldSpawns then
        self:retireWorldSpawns(recovery.worldSpawns, recovery.worldKey, "SC reload")
        recovery.worldSpawns = nil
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
    local best = prior.actor
    if best then
        if not owns(best, prior.uid, ctx.worldKey) then
            if self.entries[id] then self.entries[id].restoreAt = math.huge end
            return
        end
    else
        local bestDistance
        for _, object in ipairs(self.native:scan(def) or {}) do
            if owns(object, prior.uid, ctx.worldKey) then
                local candidatePos = Actor.position(object)
                local d = candidatePos and Actor.distance2(candidatePos, eve)
                if d and d <= 50000^2 and (not bestDistance or d < bestDistance) then
                    best, bestDistance = object, d
                end
            end
        end
        if not best then return end
    end
    local pos = Actor.position(best)
    if not pos or Actor.distance2(pos, eve) > 50000^2 then return end
    local settings = Config.companion(self.config, id)
    if prior.settings and (prior.settings.stance ~= settings.stance
        or prior.settings.stanceExplicit ~= settings.stanceExplicit) then
        if self.stances[id] then self.stances[id], self.dirty = nil, true end
    end
    local entry = self:entry(id, prior.uid, def.form, prior.tribeMode or "drone")
    local skills = prior.skills
    local auditPending = prior.auditPending
    if skills == nil then
        skills = self.skills:prepare(def)
        auditPending = skills == nil
    end
    entry.actor, entry.skills, entry.auditPending = best, skills or {}, auditPending
    entry.lastTeleport, entry.expectedActorType = prior.lastTeleport, prior.expectedActorType
    entry.holding, self.nextImpactCheck = prior.holding, nil
    self:syncOwnedAddresses()
    local ok = self.native:mark(best, prior.uid, entry.tribe)
    if not ok then
        self:lose(entry, now, true)
        return
    end
    self:captureSpeed(entry)
    self:syncAppearance(entry)
    if def.boss and self.config.native_ai ~= false and self.config.disable_grabs == false then
        entry.nativeTree = self:resolveGuestTree(def, best)
    end
    if Actor.hidden(best) then
        entry.hidden = true
        self:transition(entry, "hidden")
    elseif state == "playable" then
        if self:install(entry, self:wantedTree(entry, entry.requested, now)) then
            self:transition(entry, entry.holding and "holding" or "following")
        else
            self:lose(entry, now, true)
        end
    end
end

function Companions:lose(entry, now, destroy, down)
    local id = entry.slotId or entry.def.id
    if destroy then
        self:retire(entry, entry.actor, self.worldKey, "SC lost")
    elseif entry.actor then
        self:restoreSpeed(entry)
        self:restoreAppearance(entry)
        self:releasePassThrough(entry)
        Actor.stopMove(entry.actor)
        Actor.forgetController(entry.actor)
        self.native:unmark(entry.actor, entry.uid)
    end
    entry.actor, entry.hidden, entry.distance = nil, false, 0
    entry.holding, entry.returnWarped, entry.peerIgnored = nil, nil, nil
    entry.unitBattle, entry.hookUnitBattle, entry.unitBattleUntil, entry.hasValidLock = nil, nil, nil, nil
    entry.nativeCooldownUntil, entry.vetoCooldownUntil, entry.vetoEvePos, entry.eveLeaving = nil, nil, nil, nil
    self.nextImpactCheck = nil
    self:syncOwnedAddresses()
    if isGuestSlot(id) then
        if down then
            self:deactivate(id)
        else
            entry.restoreAt = now + 1
            self:transition(entry, "lost")
        end
        return
    end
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
                if not ok then
                    entry.treeRetryAt = now + 2
                    if value == "passive" and entry.installed then
                        Actor.stopMove(entry.actor)
                        Actor.stop(entry.actor, "SC disengage")
                        entry.installed, entry.installedSense = nil, nil
                    end
                end
                canMove = ok and entry.installed ~= "native"
            else
                canMove = false
            end
            if not canMove and action.reason == "enterRegroup" then desired = "regrouping" end
        elseif name == "setSpeed" then
            if now >= (entry.speedRetryAt or -math.huge) then self:setSpeed(entry, value) end
        elseif canMove and name == "warp" then
            local ok = self:warp(entry, ctx, now, action.reason, action.offscreen)
            entry.follow:applied(action, ok, now)
            if not ok and desired == "regrouping" then desired = "following" end
        elseif canMove and name == "moveToActor" then
            local code, _, attempted = Actor.moveToActor(entry.actor, ctx.pawn, value)
            if code ~= nil or attempted then entry.moveRequests = entry.moveRequests + 1 end
            entry.follow:applied(action, code == 2, now, code == 1)
        elseif canMove and name == "moveToPoint" then
            local point, reason = self.native:projectPoint(ctx, value, position, entry.actor)
            if not point then
                entry.follow:standRejected(now, reason == "deferred")
            elseif entry.follow:projected(point, position) then
                local ok, _, attempted = self.native:moveToPoint(entry.actor, point)
                if ok or attempted then entry.moveRequests = entry.moveRequests + 1 end
                entry.follow:applied(action, ok, now)
                if ok then desired = "following" else entry.follow:standRejected(now) end
            end
        elseif name == "stopMove" then
            Actor.stopMove(entry.actor)
            entry.follow:resetMotion()
        end
    end
    return desired
end

function Companions:surveyEntry(entry, ctx, state, view, now)
    local slotId = entry.slotId or entry.def.id
    local cutsceneReset = entry.hidden or state == "cinematic"
        or (self.recentCinematicUntil ~= nil and now < self.recentCinematicUntil)
    if Actor.valid(entry.actor) and not owns(entry.actor, entry.uid, ctx.worldKey) then
        if Actor.hasStoryTag(entry.actor) then
            self:deactivate(slotId)
            self:syncOwnedAddresses()
        else
            -- Supply Camp rests and level resets return dynamic pawns to the engine pool
            -- during cutscenes (cutsceneReset == true -> auto-restore); losing ownership
            -- during normal gameplay counts as defeat (down = true -> respects survival.revive).
            self:disownPooled(entry)
            self:lose(entry, now, false, not cutsceneReset)
        end
        return
    end
    if state == "cinematic" then
        self.recentCinematicUntil = now + 3
        if not entry.hidden and Actor.valid(entry.actor) then
            local _, actions = entry.follow:step({now = now, cinematic = true, hidden = false})
            self:followActions(entry, ctx, now, "hidden", actions)
            Actor.stop(entry.actor, "SC cinematic")
            if Actor.visibility(entry.actor, true, self.env) then
                entry.hidden = true
                self:transition(entry, "hidden")
            end
        end
        return
    end
    if not Actor.valid(entry.actor) then self:lose(entry, now, false, not entry.hidden); return end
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
    local nativeHidden = Actor.hidden(entry.actor)
    local guest = entry.def.id == GUEST
    local skill
    if not guest or entry.installed == "native" or nativeHidden then skill = Actor.runningSkill(entry.actor) end
    if entry.holding and entry.holdStopPending and skill ~= true and now >= (entry.holdStopRetryAt or 0) then
        if Actor.stopMove(entry.actor) then
            entry.holdStopPending, entry.holdStopRetryAt = nil, nil
        else
            entry.holdStopRetryAt = now + 1
        end
    end
    if self.movementWaiting then
        if not entry.movementStopped and skill ~= true then
            Actor.stopMove(entry.actor)
            entry.follow:resetMotion(true)
            entry.movementStopped = true
        end
        if (entry.installed ~= "passive" or entry.installedSense) and skill ~= true and now >= (entry.treeRetryAt or -math.huge) then
            entry.def.canSense = false
            if not self:install(entry, "passive") then
                Actor.stop(entry.actor, "SC traversal")
                entry.installed, entry.installedSense, entry.treeRetryAt = nil, nil, now + 2
            end
        end
        if not entry.hidden then self:transition(entry, entry.holding and "holding" or "idle") end
        return
    end
    entry.movementStopped = nil
    if entry.hidden then
        if not entry.returnWarped then
            entry.returnWarped = entry.holding or self:warp(entry, ctx, now, "cinematic", false)
        end
        if entry.returnWarped and now >= (entry.treeRetryAt or -math.huge) then
            local mode = entry.follow:isRegrouping() and "passive" or self:wantedTree(entry, entry.requested, now)
            if self:install(entry, mode) and Actor.visibility(entry.actor, false, self.env) then
                self:syncAppearance(entry)
                entry.hidden, entry.returnWarped = false, nil
                self:transition(entry, entry.holding and "holding" or "following")
            else
                Actor.stop(entry.actor, "SC restore failed")
                Actor.visibility(entry.actor, true, self.env)
                entry.treeRetryAt = now + 2
            end
        end
        return
    end
    -- The game can hide our companions on its own (seen 2026-11-27, cause unknown) and leave
    -- them hidden with collision on. Outside cutscenes, show them again after 2 seconds.
    if nativeHidden then
        if skill == true then
            entry.gameHiddenSince = nil
            entry.follow:pauseMotion()
            self:transition(entry, entry.holding and "holding" or "fighting")
            return
        end
        entry.gameHiddenSince = entry.gameHiddenSince or now
        if now >= entry.gameHiddenSince + 2 then
            entry.gameHiddenSince = nil
            local shown = Actor.invoke(entry.actor, "SetActorHiddenInGame", false)
            if not shown or Actor.hidden(entry.actor) then return end
            self:syncAppearance(entry)
            self.log:write("unhide:" .. slotId, slotId .. " was hidden by the game; shown again",
                "unhide:" .. slotId .. ":" .. math.floor(now))
        else
            return
        end
    else
        entry.gameHiddenSince = nil
    end
    local distance = math.floor(math.sqrt(distance2) / 10 + 0.5) * 10
    if entry.distance ~= distance then
        entry.distance, self.distanceDirty = distance, true
    end
    self:updateUnitBattle(entry, now)
    local radius = Follow.radius(entry.settings.follow, entry.followSlot)
    local vel = view.velocity
    local eveSpeed2 = vel and (vel.X * vel.X + vel.Y * vel.Y) or 0
    local movingAway = vel ~= nil and eveSpeed2 >= 350 * 350
        and ((view.eve.X - position.X) * vel.X + (view.eve.Y - position.Y) * vel.Y) > 0
        and distance2 > (radius + 120) ^ 2
    entry.eveLeaving = movingAway and entry.hasValidLock ~= true and skill ~= true
    if (view.battle or entry.unitBattle) and (entry.vetoCooldownUntil or entry.vetoEvePos) and entry.lastVeto == "leash" then
        entry.vetoCooldownUntil, entry.vetoEvePos = nil, nil
    elseif entry.vetoEvePos and Actor.distance2(view.eve, entry.vetoEvePos) >= 450 * 450 then
        entry.vetoEvePos = nil
    end
    local vetoCooling = (entry.vetoCooldownUntil ~= nil and now < entry.vetoCooldownUntil)
        or (not view.battle and not entry.unitBattle and entry.vetoEvePos ~= nil)
    if vetoCooling and guest then entry.def.canSense = false end
    local checkLock = not vetoCooling and guest and entry.guestTree ~= nil and entry.requested == true
        and now >= (entry.nativeCooldownUntil or -math.huge) and not entry.follow:isRegrouping()
    local mode = vetoCooling and "passive" or self:wantedTree(entry, entry.requested, now)
    local blocked, hasEnemy
    if mode ~= "passive" or checkLock then
        local engagedLeash = view.battle == true or entry.hasValidLock == true
        blocked, hasEnemy = self.native:lockBarrier(entry, ctx, now, engagedLeash)
        if not blocked and hasEnemy then
            entry.eveLeaving = false
            if mode ~= "native" then
                mode = self:wantedTree(entry, entry.requested, now)
            end
        end
    end
    if blocked then
        entry.hookUnitBattle, entry.unitBattleUntil, entry.unitBattle = false, nil, false
        if guest then entry.def.canSense = false end
        if blocked ~= entry.lastVeto then
            self.log:write("target:" .. slotId, slotId .. " target veto: " .. blocked,
                blocked .. ":" .. tostring(entry.lockTarget))
        end
        if mode == "native" or entry.installed == "native" or entry.nativeTree or entry.guestTree then
            entry.nativeCooldownUntil = now + (guest and 3 or 5)
        end
        if blocked == "leash" then
            entry.vetoCooldownUntil = now + (view.battle and 1.5 or 5)
            if not view.battle and not entry.unitBattle then
                entry.vetoEvePos = {X = view.eve.X, Y = view.eve.Y, Z = view.eve.Z}
            end
        end
        mode = "passive"
        if (entry.installed ~= mode or entry.installedSense) and (blocked == "friendly" or not skill)
            and now >= (entry.treeRetryAt or -math.huge) then
            Actor.stopMove(entry.actor)
            entry.follow:resetMotion(true)
            if not self:install(entry, mode) then
                Actor.stop(entry.actor, "SC unsafe target")
                entry.installed, entry.installedSense, entry.treeRetryAt = nil, nil, now + 2
            end
        end
    end
    entry.lastVeto = blocked or nil
    if not blocked and guest and mode == "passive" and entry.installed == "passive"
        and (entry.def.canSense == true) ~= (entry.installedSense == true)
        and not entry.follow:isRegrouping() and now >= (entry.treeRetryAt or -math.huge) then
        if not self:install(entry, "passive") then entry.treeRetryAt = now + 2 end
    end
    local combatSolid = view.battle == true or hasEnemy == true or entry.unitBattle == true
    self:ensurePassThrough(entry, ctx.pawn, now, combatSolid)
    local observeCombat = not guest or entry.installed == "native" and mode == "native"
    local desired, actions = entry.follow:step({
        now = now, slot = entry.followSlot, settings = entry.settings, position = position,
        eve = view.eve, eveVelocity = view.velocity, yaw = view.yaw,
        grounded = Actor.isGrounded(entry.actor),
        eveBattle = (not guest or mode == "native") and (view.battle or entry.unitBattle == true),
        hasEnemy = hasEnemy == true,
        inCombat = hasEnemy == true and mode ~= "passive",
        standAngle = guest and entry.def.slotAngle or nil,
        claimedAt = entry.claimedAt, holding = entry.holding,
        speed2 = not entry.holding and Actor.speed2(entry.actor),
        moveStatus = not entry.holding and Actor.moveStatus(entry.actor),
        moveType = observeCombat and not entry.holding and Actor.lastMoveType(entry.actor),
        skill = skill,
        installed = entry.installed,
        battleMode = mode, speed = entry.runSpeed,
        originalSpeed = entry.originalRunSpeed, runSpeed = entry.def.runSpeed, catchSpeed = entry.def.catchSpeed,
    })
    self:transition(entry, self:followActions(entry, ctx, now, desired, actions, position))
end

function Companions:updateBattle(eve, now)
    local skill = Actor.runningSkill(eve)
    local polled = Actor.call(eve, "IsBattle")
    local event = self.battleEvent
    self.battleEvent = nil
    if event ~= nil then
        self.hookBattle = event
        self.ignoreBattleUntil = not event and polled ~= false and (now + 3) or nil
        self.ignoreExitSkill = not event and skill == true
        if not event then self.lastEveSkill = nil end
    elseif self.lastBattlePoll == true and polled == false then
        self.hookBattle = false
    end
    if polled == false or (self.ignoreBattleUntil ~= nil and now >= self.ignoreBattleUntil) then
        self.ignoreBattleUntil = nil
    end
    if skill == false then self.ignoreExitSkill = false end
    if skill and not self.ignoreExitSkill then
        self.lastEveSkill = now
        self.ignoreBattleUntil = nil
    end
    self.lastBattlePoll = polled
    local recentSkill = self.lastEveSkill ~= nil and now < self.lastEveSkill + SKILL_BATTLE_HOLD
    local battle = (polled == true and self.ignoreBattleUntil == nil) or self.hookBattle == true or recentSkill
    if battle ~= (self.inBattle == true) then
        self.inBattle, self.statusDirty = battle, true
        self.log:write("battle", "EVE battle " .. (battle and "on" or "off") .. " (poll=" .. tostring(polled)
            .. ", hook=" .. tostring(self.hookBattle == true) .. ", skill=" .. tostring(recentSkill) .. ")")
    end
end

function Companions:updateMovement(eve, now)
    local mode = Actor.get(Actor.movement(eve), "MovementMode")
    local pauseForJump = self.state == "cinematic" or not self:anyInCombat()
    if mode == 4 or mode == 5 or ((mode == 3 or mode == 6) and pauseForJump) then
        self.normalSince = nil
        self.specialSince = self.specialSince or now
        if now >= self.specialSince + MOVEMENT_HOLD then self.movementWaiting = true end
    elseif mode == 1 or mode == 2 or ((mode == 3 or mode == 6) and not pauseForJump) then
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
    self:syncOwnedAddresses()
    if state == "cinematic" then self.recentCinematicUntil = now + 3 end
    for _, entry in pairs(self.entries) do
        if entry.state == "down" then self:updateDown(entry, now) end
    end
    if ctx then
        self:pruneWorldSpawns(ctx.worldKey)
    else
        self.specialSince, self.normalSince = nil, nil
    end
    if state ~= "playable" and state ~= "cinematic" then
        self.lastEve, self.lastEveAt = nil, nil
        for _, entry in pairs(self.entries) do entry.follow:pauseMotion() end
        return
    end
    local eve = state == "playable" and Actor.position(ctx.pawn)
    if state == "playable" and not eve then
        self:updateMovement(ctx.pawn, now)
        return
    end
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
    self:updateMovement(ctx.pawn, now)
    local activeSlot = 0
    local squadHasLock = false
    for _, id in ipairs(Roster.order) do
        local rosterEntry = self.entries[id]
        if rosterEntry and rosterEntry.actor then
            rosterEntry.followSlot = activeSlot
            activeSlot = activeSlot + 1
            if rosterEntry.hasValidLock == true and not rosterEntry.lastVeto then squadHasLock = true end
        end
    end
    self.squadHasLock = squadHasLock
    -- A jump is travel even during special movement: the travel flag keeps a distant
    -- companion from counting as defeated, and the warp itself waits for normal movement.
    local slotCount = #ALL_SLOTS
    self.surveyFirst = (self.surveyFirst or 0) % slotCount + 1
    for offset = 0, slotCount - 1 do
        local index = (self.surveyFirst + offset - 1) % slotCount + 1
        local entry = self.entries[ALL_SLOTS[index]]
        if entry and entry.actor then
            if jumped then
                if entry.holding then entry.holding, entry.holdStopPending, self.statusDirty = nil, nil, true end
                entry.follow:travel(now)
            end
            self:surveyEntry(entry, ctx, state, view, now)
        end
    end
end

function Companions:syncImpact(ctx, now)
    if self.suspended then return end
    now = now or self.clock()
    if not self.impact:hasIncompleteWork() and now < (self.nextImpactCheck or -math.huge) then
        return
    end
    if self.skills and self.skills.tables then
        self.impact:primeTables(self.skills.tables.skills, nil)
    end
    local wanted
    if self.config.reduce_impact ~= false then
        wanted = {}
        local blocked = {}
        for _, item in ipairs(self.worldSpawns) do
            if item and item.row and Actor.valid(item.actor) and Actor.inWorld(item.actor, ctx)
                and not Actor.hidden(item.actor) then
                blocked[item.row] = true
            end
        end
        for rowKey, hostile in pairs(self.hostilePeers) do
            if Actor.valid(hostile) and Actor.inWorld(hostile, ctx) and not Actor.hidden(hostile)
                and not Actor.taggedUid(hostile) and Actor.tribe(hostile) == "Monster" then
                local pos = Actor.position(hostile)
                local evePos = Actor.position(ctx.pawn)
                if pos and evePos and Actor.distance2(pos, evePos) <= DOWN_DISTANCE2 then
                    blocked[rowKey] = true
                else
                    self.hostilePeers[rowKey] = nil
                end
            else
                self.hostilePeers[rowKey] = nil
            end
        end
        for _, id in ipairs(Roster.order) do
            local entry = self.entries[id]
            local rowKey = entry and entry.def and entry.def.characterRow
            if rowKey and not blocked[rowKey] and owns(entry.actor, entry.uid, ctx.worldKey) then
                wanted[rowKey] = true
            end
        end
    end
    self.impact:sync(wanted)
    if not self.impact:hasIncompleteWork() then
        self.nextImpactCheck = now + 0.25
    else
        self.nextImpactCheck = nil
    end
end

-- Cold skill data must never keep a summon in the command queue. A verified
-- ally follows with the passive graph while its own approved moves are prepared.
function Companions:advanceSkillAudit(ctx)
    local nextEntry
    for _, id in ipairs(Roster.order) do
        local entry = self.entries[id]
        if entry and entry.auditPending and owns(entry.actor, entry.uid, ctx.worldKey) then
            nextEntry = nextEntry or entry
            if self.skills.task and self.skills.task.key == entry.def.characterRow then nextEntry = entry; break end
        end
    end
    if nextEntry then
        local skills = self.skills:prepare(nextEntry.def)
        if skills then
            nextEntry.skills, nextEntry.auditPending, self.statusDirty = skills, false, true
            self.log:write(nil, ("Companion %s ready: %d audited attacks"):format(nextEntry.def.id, #skills))
        end
        return true
    end
end

function Companions:pump(ctx, state, writeSlot)
    local now = self.clock()
    self.auditStepped = false
    self.native:beginNavigationPump(ctx and ctx.worldKey)
    if not ctx and self.contextReady then
        -- Restore while the old component is still writable during travel.
        for _, entry in pairs(self.entries) do self:restoreSpeed(entry) end
    end
    self.state, self.contextReady = state, ctx ~= nil
    if ctx then self:changeWorld(ctx.worldKey) end
    local eve = ctx and ctx.pawn
    if self.eve ~= eve then
        local address = Actor.address(eve)
        if not address or self.eveAddress ~= address then
            if self.dlcAvailable == false then
                self.dlcAvailable, self.dlcRetryAt, self.featuresDirty = nil, nil, true
            end
            self.inBattle, self.hookBattle, self.lastEveSkill, self.battleEvent = false, false, nil, nil
            self.lastBattlePoll, self.ignoreBattleUntil, self.ignoreExitSkill = nil, nil, nil
            self.specialSince, self.normalSince = nil, nil
        end
        self.eve, self.eveAddress = eve, address
    end
    if ctx and state == "playable" then
        self.playableSince = self.playableSince or now
        if next(self.cleanup) then self:retryCleanup(ctx, now) end
        if self.navigationWorld ~= ctx.worldKey then
            self.navigationWorld = ctx.worldKey
            self.native:resolveNavigation()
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
        local ok, code, data = self:pollSpawn(spawn, ctx, state, now, true)
        if ok ~= nil then
            self:spawnLog(spawn.entry.def, spawn.times, code)
            self.interruptedSpawn = nil
            -- Retry only after a matching arrival was positively identified and retired.
            if data and data.cleanup then self:resumeAutomatic(spawn.entry.slotId or spawn.entry.def.id, now) end
        end
    elseif self.job then
        self:advanceJob(ctx, state, now)
    elseif ctx and state == "playable" and not self.suspended then
        if self.pendingTribeRefresh then
            self.pendingTribeRefresh = nil
            local targetMode = self.config.tribe_mode or "npc"
            local ids, snapshots = {}, {}
            for _, slot in ipairs(ALL_SLOTS) do
                local entry = self.entries[slot]
                if entry and entry.tribeMode ~= targetMode and owns(entry.actor, entry.uid, ctx.worldKey) then
                    ids[#ids + 1] = slot
                    snapshots[slot] = {
                        form = entry.def.form,
                        savedForm = self.forms[slot],
                        wasActive = self.active[slot] == true,
                        holding = entry.holding,
                        guestRow = isGuestSlot(slot) and entry.def.characterRow or nil,
                        restoreFight = isGuestSlot(slot) and entry.requested or nil,
                    }
                end
            end
            if #ids > 0 then
                self:newJob("refresh_appearance", ids, {snapshots = snapshots}, now, true)
                self:advanceJob(ctx, state, now)
                if ctx and state == "playable" and not self.auditStepped then self:advanceSkillAudit(ctx) end
                self:refreshBattleHook()
                self:persist(now, writeSlot)
                return
            end
        end
        if #self.keyQueue > 0 then
            local key = table.remove(self.keyQueue, 1)
            local id = key.args and key.args.id
            local entry = id and self.entries[id]
            local cmd = entry and (entry.actor or entry.state == "down") and "dismiss" or "summon"
            if key.name == "recall_all" then
                self:newJob("recall", Roster.order, {}, now, true)
            elseif key.name == "summon_all" then
                self:newJob("summon", Roster.order, {}, now, true)
            elseif key.name == "dismiss_all" then
                self:newJob("dismiss", Roster.order, {}, now, true)
            elseif key.name == "hold" or key.name == "cycle_stance" or key.name == "toggle_pass_through"
                or key.name == "summon_last_codex" or key.name == "clear_codex" then
                self:command(key.name, key.args or {})
                if self.job then self.job.internal = true end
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
            if not self.job then
                for _, slot in ipairs(GUEST_SLOTS) do
                    local entry = self.entries[slot]
                    if entry and not entry.actor and entry.state == "lost" and now >= (entry.restoreAt or -math.huge) then
                        self:newJob("summon", {slot}, {
                            row = entry.def.characterRow, role = "ally", restoreFight = entry.requested,
                        }, now, true)
                        self:advanceJob(ctx, state, now)
                        break
                    end
                end
            end
        end
    end
    if ctx and state == "playable" and not self.auditStepped then
        self.auditStepped = self:advanceSkillAudit(ctx) == true
    end
    if ctx and state == "playable" and not self.spawn and not self.auditStepped then
        self:syncImpact(ctx, now)
    end
    self:refreshBattleHook()
    self:persist(now, writeSlot)
end

function Companions:status(throttleDistance)
    if not self.statusDirty then
        if not self.distanceDirty then return end
        if throttleDistance and self.clock() < (self.nextDistancePublish or -math.huge) then return end
    end
    self.statusDirty, self.distanceDirty = false, false
    if throttleDistance then self.nextDistancePublish = self.clock() + 1 end
    local results = Json.array()
    for _, id in ipairs(Roster.order) do
        local entry = self.entries[id]
        if entry then
            results[#results + 1] = {id = id, uid = entry.uid, state = entry.state,
                auditPending = entry.auditPending == true,
                stance = (entry.skills and #entry.skills == 0 and not entry.nativeTree and not entry.auditPending)
                    and "passive" or entry.requested,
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
    local guests = Json.array()
    for _, slot in ipairs(GUEST_SLOTS) do
        local g = self.entries[slot]
        if g then
            guests[#guests + 1] = {
                id = slot, row = g.def.characterRow, state = g.state, distance = g.distance,
                canFight = g.guestTree ~= nil, fight = g.requested == true, combatReason = g.combatReason,
            }
        end
    end
    local primaryGuest = guests[1]
    local worldSpawns = (#self.worldSpawns > 0 or self.lastCodex ~= nil) and {
        count = #self.worldSpawns,
        lastRow = self.lastCodex and self.lastCodex.row or nil,
        lastRole = self.lastCodex and self.lastCodex.role or nil,
    } or nil
    return results, events, primaryGuest, worldSpawns, #guests > 0 and guests or nil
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
