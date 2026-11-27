-- One CharacterTable override from spawn request through actor claim.
-- :begin(definition, tribe?, settings?) returns true and the expected actor type.
-- :restore() confirms the original fields on a fresh row and can be retried.
-- :behaviorTreePath(definition) reads the row's package path after the spawn.
local Override = require("sc_table_override")
local SpawnTribe = {}
SpawnTribe.__index = SpawnTribe
SpawnTribe.tribes = {npc = "NPC", drone = "Drone"}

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
    return setmetatable({env = env or _G, pending = pending}, SpawnTribe)
end

function SpawnTribe:hasPending()
    return self.pending ~= nil
end

function SpawnTribe:behaviorTreePath(definition)
    return pcall(function()
        local data = Override.data(self.env, PATH)
        local row = Override.row(data, definition.characterRow, definition.characterId)
        local path = row.BehaviorTreeRes
        if path ~= nil and type(path) ~= "string" then path = path:ToString() end
        return path
    end)
end

function SpawnTribe:begin(definition, tribe, settings)
    if self.pending then return nil, "CharacterTable override already pending" end
    tribe = tribe or SpawnTribe.tribes.npc
    local ok, expected = pcall(function()
        local data = Override.data(self.env, PATH)
        local fields = settings and STATS_FIELDS or FIELDS
        local edit = Override.snapshot(PATH, data, definition.characterRow, fields, definition.characterId)
        local actorType = edit.original.ActorType
        assert(math.tointeger(actorType) and actorType >= 0 and actorType <= BOSS_MONSTER,
            "CharacterTable ActorType is outside ESBActorType")
        local values = {}
        if tribe == SpawnTribe.tribes.npc and definition.characterRow == "N_TachyNPC" then
            assert(edit.original.Tribe == tribe, "Human Tachy CharacterTable row must already be NPC")
            if not settings then return actorType end
        else
            values.Tribe = tribe
            if actorType == BOSS_MONSTER then
                -- The HUD effect of this override still needs an in-game readback.
                values.ActorType = MONSTER
            else
                edit.original.ActorType = nil
            end
        end
        if settings then setStats(values, edit.original, settings) end
        self.pending = edit
        Override.apply(self.env, edit, values)
        return values.ActorType or actorType
    end)
    if ok then return true, expected end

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
