-- One CharacterTable override from spawn request through actor claim.
-- :begin(definition, tribe?, settings?) returns true, expected actor type, and row metadata.
-- :restore() confirms the original fields on a fresh row and can be retried.
-- :behaviorTreePath(definition) reads the row's package path after the spawn.
local Override = require("sc_table_override")
local SpawnTribe = {}
SpawnTribe.__index = SpawnTribe
SpawnTribe.tribes = {npc = "NPC", drone = "Drone", monster = "Monster"}

local PATH = "/Game/Local/Data/CharacterTable.CharacterTable"
local FIELDS = {{"Tribe", "name"}, {"ActorType"}}
local STATS_FIELDS = {FIELDS[1], FIELDS[2], {"MaxHP", "stat"}, {"HPRegenPerSecond", "stat"}, {"PhysicAttackPower", "stat"}}
local MONSTER, BOSS_MONSTER = 3, 4 -- ESBActorType

local function statValue(original, value)
    -- Preserve the numeric representation exposed by the reflected property.
    if math.type(original) == "integer" then value = math.floor(value + 0.5) end
    return Override.number(value)
end

local function setStats(values, original, settings)
    local daily, survival = settings.scaling.daily, settings.survival
    local maxHP = statValue(original.MaxHP, original.MaxHP * 100 / daily.taken)
    values.MaxHP = maxHP
    -- Regen off keeps the character's own regen instead of removing it.
    values.HPRegenPerSecond = statValue(original.HPRegenPerSecond,
        survival.regen and maxHP * survival.regen_rate / 100 or original.HPRegenPerSecond)
    values.PhysicAttackPower = statValue(original.PhysicAttackPower, original.PhysicAttackPower * daily.damage / 100)
end

function SpawnTribe.new(env, pending)
    return setmetatable({env = env or _G, pending = pending, btPaths = {}}, SpawnTribe)
end

function SpawnTribe:hasPending()
    return self.pending ~= nil
end

function SpawnTribe:behaviorTreePath(definition)
    local key = definition and definition.characterRow
    if key and self.btPaths[key] ~= nil then
        return true, self.btPaths[key] or nil
    end
    local ok, path = pcall(function()
        self.data = Override.data(self.env, PATH, self.data)
        local row = Override.row(self.data, definition.characterRow, definition.characterId)
        local raw = row.BehaviorTreeRes
        if raw ~= nil and type(raw) ~= "string" then raw = raw:ToString() end
        return raw
    end)
    if ok and key then self.btPaths[key] = path or false end
    return ok, path
end

local function rowStances(row)
    local stances, found = {}, false
    local function add(alias)
        if type(alias) ~= "string" and alias ~= nil then
            local ok, text = pcall(alias.ToString, alias)
            alias = ok and text or nil
        end
        if type(alias) == "string" and alias ~= "" and alias ~= "None" then
            stances[alias], found = true, true
        end
    end
    local okDefault, defaultAlias = pcall(function() return row.DefaultStanceAlias end)
    if okDefault then add(defaultAlias) end
    local okList, list = pcall(function() return row.StanceAliasArray end)
    if okList and (type(list) == "table" or (type(list) == "userdata" and (type(list.IsValid) ~= "function" or list:IsValid()))) then
        local n = type(list.GetArrayNum) == "function" and list:GetArrayNum() or #list
        for i = 1, (math.tointeger(n) or 0) do add(list[i]) end
    end
    return found and stances or nil
end

function SpawnTribe:begin(definition, tribe, settings)
    if self.pending then return nil, "CharacterTable override already pending" end
    tribe = tribe or SpawnTribe.tribes.npc
    local ok, expected, meta = pcall(function()
        self.data = Override.data(self.env, PATH, self.data)
        local data = self.data
        local fields = settings and STATS_FIELDS or FIELDS
        local edit, row = Override.snapshot(PATH, data, definition.characterRow, fields, definition.characterId)
        local actorType = edit.original.ActorType
        assert(math.tointeger(actorType) and actorType >= 0 and actorType <= BOSS_MONSTER,
            "CharacterTable ActorType is outside ESBActorType")
        local info = {originalTribe = edit.original.Tribe, stances = rowStances(row)}
        local values = {}
        if tribe == SpawnTribe.tribes.npc and definition.characterRow == "N_TachyNPC" then
            assert(edit.original.Tribe == tribe, "Human Tachy CharacterTable row must already be NPC")
            if not settings then return actorType, info end
        else
            values.Tribe = tribe
            if tribe ~= "Monster" and actorType == BOSS_MONSTER then
                -- The HUD effect of this override still needs an in-game readback.
                values.ActorType = MONSTER
            else
                edit.original.ActorType = nil
            end
        end
        if settings then setStats(values, edit.original, settings) end
        self.pending = edit
        Override.apply(self.env, edit, values)
        return values.ActorType or actorType, info
    end)
    if ok then return true, expected, meta end

    local restored, restoreReason = self:restore()
    if not restored then expected = tostring(expected) .. " | restore failed: " .. tostring(restoreReason) end
    return nil, expected
end

function SpawnTribe:restore()
    local edit = self.pending
    if not edit then return true end
    -- An older handoff may contain only a Tribe snapshot after a soft reload.
    if edit.definition then
        edit = {data = edit.data, path = PATH, key = edit.definition.characterRow,
            id = edit.definition.characterId, fields = FIELDS, original = {Tribe = edit.original}}
        self.pending = edit
    end
    local ok, reason = Override.restore(self.env, edit)
    if not ok then return nil, reason end
    self.pending = nil
    return true
end

return SpawnTribe
