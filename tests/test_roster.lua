package.path = "runtime/Scripts/?.lua;" .. package.path

local roster = require("sc_roster")

local expected = {
    tachy = {"迅驰", "Tachy", 20020, "/Game/Art/Character/NPC/CH_NPC_TachyNPC", "CH_NPC_TachyNPC_Blueprint", false,
        520, 760, 210, "N_TachyNPC_", "LightAttack01 LightAttack02 LightAttack03 LightAttack04 StrongAttack01 StrongAttack02 StrongAttack03 SlashChain"},
    raven = {"渡鸦", "Raven", 50530, "/Game/Art/Character/Monster/CH_M_NA_53", "CH_M_NA_53_Blueprint", false,
        560, 760, 150, "M_Raven_", "Slash SlashChain SlashCombo SlashChainCombo MoveCombo ChaseCombo BurstSpinCombo BurstAreaSlash SwordAuraCombo"},
    scarlet = {"红莲", "Scarlet", 59610, "/Game/DLC_2/Art/Character/Monster/CH_M_NA_961", "CH_M_NA_961_Blueprint", 3596190,
        660, 980, 180, "M_Scarlet_", "Swing SwingFast SwingTriple SwingCombo Stinger AreaSlash BlinkCut AirDashCut KickStamp JumpStampSlash"},
}

local expectedCombat = {
    tachy = {
        approach = 180, range = 580, cooldown = 5, dash = "SlashChain",
        groups = {
            {55, "LightAttack01 LightAttack02 LightAttack03 LightAttack04"},
            {45, "StrongAttack01 StrongAttack02 StrongAttack03"},
        },
    },
    raven = {
        approach = 200, range = 640, cooldown = 5, dash = "ChaseCombo",
        groups = {
            {20, "SlashCombo"}, {20, "SlashChainCombo"}, {20, "BurstSpinCombo"},
            {15, "BurstAreaSlash"}, {15, "MoveCombo"}, {10, "SlashChain"},
        },
    },
    scarlet = {
        approach = 200, range = 640, cooldown = 4, dash = "SwingApproach",
        groups = {
            {15, "SwingCombo"}, {15, "SwingTriple"}, {12, "AreaCombo"}, {12, "BlinkCombo"},
            {10, "AreaSlash"}, {10, "BlinkCut"}, {8, "AirDashCut"}, {6, "JumpStampSlash"},
            {6, "KickStamp"}, {6, "Stinger"},
        },
    },
}

assert(table.concat(roster.order, ",") == "tachy,raven,scarlet")
local defaults = {tachy = "human", raven = "human", scarlet = "boss"}
for _, id in ipairs(roster.order) do
    local companion = assert(roster[id])
    local def = assert(roster.select(id))
    local zh, en, characterId, folder, blueprint, dlc, runSpeed, catchSpeed, angle, prefix, skills = table.unpack(expected[id])
    assert(companion.defaultForm == defaults[id] and companion.forms[1] == def)
    assert(companion.id == id and companion.name.zh == zh and companion.name.en == en)
    assert(companion.className == def.className and companion.characterId == def.characterId)
    assert(def.form == defaults[id] and roster.select(id, def.form) == def)
    assert(def.id == id and def.characterId == characterId)
    assert(type(def.name.zh) == "string" and type(def.name.en) == "string" and not def.experimental)
    assert(def.className == blueprint .. "_C")
    assert(def.classPath == folder .. "/Blueprints/" .. blueprint .. "." .. def.className and def.dlc == dlc)
    assert(def.characterRow == prefix:sub(1, -2))
    assert(def.runSpeed == runSpeed and def.catchSpeed == catchSpeed and def.slotAngle == angle and def.slotRadius == 300)
    local index = 0
    for alias in skills:gmatch("%S+") do
        index = index + 1
        assert(def.skills[index] == prefix .. alias)
    end
    assert(#def.skills == index)

    local combat = assert(def.combat)
    local config = expectedCombat[id]
    assert(companion.combat == combat and combat.approach == config.approach)
    assert(#combat.groups == #config.groups)
    for i, group in ipairs(combat.groups) do
        local weight, aliases = table.unpack(config.groups[i])
        assert(group.range == config.range and group.weight == weight)
        local step = 0
        for alias in aliases:gmatch("%S+") do
            step = step + 1
            assert(group.skills[step] == prefix .. alias)
        end
        assert(#group.skills == step)
    end
    assert(combat.dash.skill == prefix .. config.dash and combat.dash.min_range == config.range)
    assert(combat.dash.max_range == 1000 and combat.dash.cooldown == config.cooldown and combat.dash.first_delay == 0.5)
end

local infected = assert(roster.select("tachy", "infected"))
assert(infected.characterId == 50210 and infected.characterRow == "M_Tachy")
assert(infected.className == "CH_M_NA_21_Blueprint_C")
assert(infected.classPath == "/Game/Art/Character/Monster/CH_M_NA_21/BluePrints/CH_M_NA_21_Blueprint.CH_M_NA_21_Blueprint_C")
local beast = assert(roster.select("raven", "beast"))
assert(beast.characterId == 50420 and beast.characterRow == "M_RavenBeast")
assert(beast.className == "CH_M_NA_42_Blueprint_C")
assert(beast.classPath == "/Game/Art/Character/Monster/CH_M_NA_42/Blueprints/CH_M_NA_42_Blueprint.CH_M_NA_42_Blueprint_C")
for _, def in ipairs({infected, beast}) do
    local default = roster.select(def.id)
    assert(roster[def.id].forms[2] == def and #roster[def.id].forms == 2)
    assert(def.experimental and def.classUnconfirmed == false and def.boss and def.dlc == false and #def.skills >= 8)
    assert(def.name.zh ~= default.name.zh and def.name.en ~= default.name.en)
    assert(def.slotAngle == default.slotAngle and def.runSpeed >= 560 and def.catchSpeed >= 780)
    assert(def.combat and #def.combat.groups == 4 and def.combat.dash and def.combat.dash.max_range == 1000)
end
assert(#roster.scarlet.forms == 1 and roster.select("scarlet").boss)
assert(roster.select("raven").boss and not roster.select("tachy").boss)
assert(roster.select("unknown") == nil and roster.select("order") == nil and roster.select("select") == nil)
assert(roster.select("tachy", "beast") == nil and roster.select("raven", false) == nil)

print("roster ok")
