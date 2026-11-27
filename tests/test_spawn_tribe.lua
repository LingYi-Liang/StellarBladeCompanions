package.path = "runtime/Scripts/?.lua;" .. package.path

local SpawnTribe = require("sc_spawn_tribe")
local raven = {characterRow = "M_Raven", characterId = 50530}
local tachy = {characterRow = "N_TachyNPC", characterId = 20020}
local scarlet = {characterRow = "M_Scarlet", characterId = 59610}

local function fixture(definition, tribe, actorType)
    definition = definition or raven
    local state = {value = tribe or "Monster", actorType = actorType or 4,
        id = definition.characterId, reads = 0, writes = {}, valid = true,
        stats = {MaxHP = 1000.0, HPRegenPerSecond = 4.0, PhysicAttackPower = 124.0}}
    local tableObject = {
        IsValid = function() return state.valid end,
        FindRow = function(_, key)
            assert(state.valid)
            state.reads = state.reads + 1
            if key ~= definition.characterRow or state.missing then return end
            return setmetatable({ID = state.id}, {
                __index = function(_, field)
                    if field == "Tribe" then
                        local value = state.value
                        return {ToString = function() return value end}
                    end
                    if field == "ActorType" then return state.actorType end
                    return state.stats[field]
                end,
                __newindex = function(_, field, value)
                    if field == "ActorType" then
                        assert(type(value) == "number")
                        state.writes[#state.writes + 1] = value
                        state.actorType = value
                        if state.throwType and value == 3 then error("failed after setting actor type") end
                        return
                    end
                    if state.stats[field] ~= nil then
                        state.writes[#state.writes + 1] = field
                        if field == state.dropStat then return end
                        if state.failStatRestore and field == "MaxHP" and value == 1000 then error("cannot restore HP") end
                        if math.type(state.stats[field]) == "integer" then
                            assert(math.type(value) == "integer", "native integer field requires an integer")
                            state.stats[field] = value
                        else
                            state.stats[field] = string.unpack("f", string.pack("f", value))
                        end
                        return
                    end
                    assert(field == "Tribe" and value.kind == "FName")
                    state.writes[#state.writes + 1] = value.text
                    if not state.dropDrone or value.text ~= "Drone" then
                        if state.failRestore and value.text == "Monster" then error("cannot restore") end
                        state.value = value.text
                    end
                    if state.throwDrone and value.text == "Drone" then error("failed after setting") end
                end,
            })
        end,
    }
    local env = {
        StaticFindObject = function(path)
            assert(path == "/Game/Local/Data/CharacterTable.CharacterTable")
            return tableObject
        end,
        FName = function(text) return {kind = "FName", text = text} end,
    }
    return SpawnTribe.new(env), state
end

local settings = {survival = {regen = true, regen_rate = 2},
    scaling = {daily = {taken = 80, damage = 127}, boss = {taken = 30, damage = 200}}}

do
    local tx, state = fixture(tachy, "NPC", 2)
    local ok, expectedType = tx:begin(tachy, "NPC", settings)
    assert(ok and expectedType == 2 and tx:hasPending())
    assert(state.stats.MaxHP == 1250 and state.stats.HPRegenPerSecond == 25)
    assert(state.stats.PhysicAttackPower == string.unpack("f", string.pack("f", 124 * 1.27)))
    assert(table.concat(state.writes, ",") == "MaxHP,HPRegenPerSecond,PhysicAttackPower")
    assert(tx:restore() and not tx:hasPending() and state.value == "NPC" and state.actorType == 2)
    assert(state.stats.MaxHP == 1000 and state.stats.HPRegenPerSecond == 4 and state.stats.PhysicAttackPower == 124)
end

do
    local tx, state = fixture()
    local off = {survival = {regen = false, regen_rate = 10}, scaling = {daily = {taken = 100, damage = 100}}}
    assert(tx:begin(raven, "NPC", off))
    assert(state.stats.MaxHP == 1000 and state.stats.HPRegenPerSecond == 4 and state.stats.PhysicAttackPower == 124, "regen off keeps native regen")
    assert(tx:restore() and state.stats.HPRegenPerSecond == 4)
end

do
    local tx, state = fixture()
    state.stats = {MaxHP = 1001, HPRegenPerSecond = 4, PhysicAttackPower = 124}
    assert(tx:begin(raven, "NPC", settings))
    assert(state.stats.MaxHP == 1251 and state.stats.HPRegenPerSecond == 25 and state.stats.PhysicAttackPower == 157)
    assert(tx:restore() and state.stats.MaxHP == 1001 and state.stats.HPRegenPerSecond == 4
        and state.stats.PhysicAttackPower == 124)
end

do
    local tx, state = fixture()
    state.dropStat, state.failStatRestore = "PhysicAttackPower", true
    local ok, reason = tx:begin(raven, "Drone", settings)
    assert(not ok and tostring(reason):find("PhysicAttackPower readback mismatch", 1, true))
    assert(tx:hasPending() and not tx:begin(raven, "NPC", settings))
    assert(state.value == "Monster" and state.actorType == 4 and state.stats.HPRegenPerSecond == 4)
    state.failStatRestore = false
    assert(tx:restore() and not tx:hasPending() and state.stats.MaxHP == 1000)
end

do
    local tx, state = fixture()
    assert(tx:restore() and state.reads == 0)
    local ok, expectedType = tx:begin(raven, "Drone")
    assert(ok and expectedType == 3 and tx:hasPending() and state.value == "Drone" and state.actorType == 3)
    assert(state.reads == 3 and table.concat(state.writes, ",") == "Drone,3")
    assert(not tx:begin(tachy) and state.reads == 3 and state.value == "Drone")
    assert(tx:restore() and not tx:hasPending() and state.value == "Monster")
    assert(table.concat(state.writes, ",") == "Drone,3,Monster,4")
    local restoredReads = state.reads
    assert(tx:restore() and state.reads == restoredReads)
end

do
    assert(SpawnTribe.tribes.npc == "NPC" and SpawnTribe.tribes.drone == "Drone")
    for _, def in ipairs({raven, scarlet}) do
        local tx, state = fixture(def)
        local ok, expectedType = tx:begin(def)
        assert(ok and expectedType == 3 and tx:hasPending())
        assert(state.value == "NPC" and state.actorType == 3)
        assert(tx:restore() and state.value == "Monster" and state.actorType == 4)
        assert(table.concat(state.writes, ",") == "NPC,3,Monster,4")
    end
end

do
    local tx, state = fixture(tachy, "NPC", 2)
    local ok, expectedType = tx:begin(tachy, "NPC")
    assert(ok and expectedType == 2 and state.value == "NPC" and not tx:hasPending())
    assert(tx:restore() and #state.writes == 0 and state.reads == 1)
    ok, expectedType = tx:begin(tachy, "Drone")
    assert(ok and expectedType == 2 and state.value == "Drone" and tx:hasPending())
    assert(tx:restore() and state.value == "NPC" and table.concat(state.writes, ",") == "Drone,NPC")
    state.value = "Monster"
    assert(not tx:begin(tachy, "NPC") and #state.writes == 2 and not tx:hasPending())
end

do
    local tx, state = fixture()
    state.id = 59610
    assert(not tx:begin(raven) and state.value == "Monster" and not tx:hasPending())
    assert(#state.writes == 0)
    state.missing = true
    assert(not tx:begin(raven) and #state.writes == 0)
    state.valid = false
    local reads = state.reads
    assert(not tx:begin(raven) and state.reads == reads)
end

do
    local tx, state = fixture()
    state.dropDrone = true
    local ok, reason = tx:begin(raven, "Drone")
    assert(not ok and tostring(reason):find("readback mismatch", 1, true))
    assert(state.value == "Monster" and not tx:hasPending())
    state.dropDrone, state.throwDrone = false, true
    ok, reason = tx:begin(raven, "Drone")
    assert(not ok and tostring(reason):find("failed after setting", 1, true))
    assert(state.value == "Monster" and not tx:hasPending())
end

do
    local tx, state = fixture()
    state.throwType, state.failRestore = true, true
    local ok, reason = tx:begin(raven, "Drone")
    assert(not ok and tostring(reason):find("restore failed", 1, true))
    assert(state.value == "Drone" and tx:hasPending() and not tx:begin(raven))
    assert(state.actorType == 4, "A failed Tribe restore must not prevent restoring ActorType")
    state.valid = false
    assert(not tx:restore() and tx:hasPending())
    state.valid, state.failRestore = true, false
    assert(tx:restore() and not tx:hasPending() and state.value == "Monster")
end

do
    local tx, state = fixture()
    state.actorType = 2
    local ok, expectedType = tx:begin(raven, "NPC")
    assert(ok and expectedType == 2 and state.value == "NPC")
    assert(tx:restore() and state.actorType == 2 and table.concat(state.writes, ",") == "NPC,Monster")
    state.actorType = "4"
    assert(not tx:begin(raven) and not tx:hasPending() and #state.writes == 2)
end

print("spawn tribe ok")
