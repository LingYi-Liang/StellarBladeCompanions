-- order lists companion IDs; roster[id] has the companion and its ordered forms.
-- select(id, form?) returns a native definition, with nil form selecting the default.
-- combat defines the approach distance, weighted skill sequences, and timed dash.
local Roster = {
    order = {"tachy", "raven", "scarlet"},
    tachy = {
        id = "tachy",
        name = {zh = "迅驰", en = "Tachy"},
        slotAngle = 210,
        slotRadius = 300,
        defaultForm = "human",
        forms = {
            {
                form = "human",
                name = {zh = "人形迅驰", en = "Human Tachy"},
                characterId = 20020,
                characterRow = "N_TachyNPC",
                classPath = "/Game/Art/Character/NPC/CH_NPC_TachyNPC/Blueprints/CH_NPC_TachyNPC_Blueprint.CH_NPC_TachyNPC_Blueprint_C",
                className = "CH_NPC_TachyNPC_Blueprint_C",
                dlc = false,
                experimental = false,
                boss = false,
                skills = {
                    "N_TachyNPC_LightAttack01", "N_TachyNPC_LightAttack02", "N_TachyNPC_LightAttack03", "N_TachyNPC_LightAttack04",
                    "N_TachyNPC_StrongAttack01", "N_TachyNPC_StrongAttack02", "N_TachyNPC_StrongAttack03", "N_TachyNPC_SlashChain",
                },
                combat = {
                    approach = 180,
                    groups = {
                        {range = 580, weight = 55, skills = {
                            "N_TachyNPC_LightAttack01", "N_TachyNPC_LightAttack02",
                            "N_TachyNPC_LightAttack03", "N_TachyNPC_LightAttack04",
                        }},
                        {range = 580, weight = 45, skills = {
                            "N_TachyNPC_StrongAttack01", "N_TachyNPC_StrongAttack02", "N_TachyNPC_StrongAttack03",
                        }},
                    },
                    dash = {
                        skill = "N_TachyNPC_SlashChain", min_range = 580, max_range = 1000,
                        cooldown = 5, first_delay = 0.5,
                    },
                },
                runSpeed = 520,
                catchSpeed = 760,
            },
            {
                form = "infected",
                name = {zh = "感染体迅驰", en = "Infected Tachy"},
                characterId = 50210,
                characterRow = "M_Tachy",
                classPath = "/Game/Art/Character/Monster/CH_M_NA_21/BluePrints/CH_M_NA_21_Blueprint.CH_M_NA_21_Blueprint_C",
                className = "CH_M_NA_21_Blueprint_C",
                classUnconfirmed = false,
                dlc = false,
                experimental = true,
                boss = true,
                skills = {
                    "M_Tachy_Swing", "M_Tachy_ComboAttack", "M_Tachy_StrongSlash", "M_Tachy_StrongSlash_2",
                    "M_Tachy_ChainSpin", "M_Tachy_SwingRushChain", "M_Tachy_FlyStamp", "M_Tachy_DashSlash",
                },
                combat = {
                    approach = 200,
                    groups = {
                        {range = 640, weight = 35, skills = {"M_Tachy_ComboAttack"}},
                        {range = 640, weight = 25, skills = {"M_Tachy_StrongSlash", "M_Tachy_StrongSlash_2"}},
                        {range = 640, weight = 20, skills = {"M_Tachy_SwingRushChain"}},
                        {range = 640, weight = 20, skills = {"M_Tachy_ChainSpin"}},
                    },
                    dash = {
                        skill = "M_Tachy_DashSlash", min_range = 640, max_range = 1000,
                        cooldown = 5, first_delay = 0.5,
                    },
                },
                runSpeed = 560,
                catchSpeed = 780,
            },
        },
    },
    raven = {
        id = "raven",
        name = {zh = "渡鸦", en = "Raven"},
        slotAngle = 150,
        slotRadius = 300,
        defaultForm = "human",
        forms = {
            {
                form = "human",
                name = {zh = "人形渡鸦", en = "Human Raven"},
                characterId = 50530,
                characterRow = "M_Raven",
                classPath = "/Game/Art/Character/Monster/CH_M_NA_53/Blueprints/CH_M_NA_53_Blueprint.CH_M_NA_53_Blueprint_C",
                className = "CH_M_NA_53_Blueprint_C",
                dlc = false,
                experimental = false,
                boss = true,
                skills = {
                    "M_Raven_Slash", "M_Raven_SlashChain", "M_Raven_SlashCombo", "M_Raven_SlashChainCombo", "M_Raven_MoveCombo",
                    "M_Raven_ChaseCombo", "M_Raven_BurstSpinCombo", "M_Raven_BurstAreaSlash", "M_Raven_SwordAuraCombo",
                },
                combat = {
                    approach = 200,
                    groups = {
                        {range = 640, weight = 20, skills = {"M_Raven_SlashCombo"}},
                        {range = 640, weight = 20, skills = {"M_Raven_SlashChainCombo"}},
                        {range = 640, weight = 20, skills = {"M_Raven_BurstSpinCombo"}},
                        {range = 640, weight = 15, skills = {"M_Raven_BurstAreaSlash"}},
                        {range = 640, weight = 15, skills = {"M_Raven_MoveCombo"}},
                        {range = 640, weight = 10, skills = {"M_Raven_SlashChain"}},
                    },
                    dash = {
                        skill = "M_Raven_ChaseCombo", min_range = 640, max_range = 1000,
                        cooldown = 5, first_delay = 0.5,
                    },
                },
                runSpeed = 560,
                catchSpeed = 760,
            },
            {
                form = "beast",
                name = {zh = "兽形渡鸦", en = "Beast Raven"},
                characterId = 50420,
                characterRow = "M_RavenBeast",
                classPath = "/Game/Art/Character/Monster/CH_M_NA_42/Blueprints/CH_M_NA_42_Blueprint.CH_M_NA_42_Blueprint_C",
                className = "CH_M_NA_42_Blueprint_C",
                classUnconfirmed = false,
                dlc = false,
                experimental = true,
                boss = true,
                skills = {
                    "M_RavenBeast_Swing", "M_RavenBeast_SwingDouble", "M_RavenBeast_SwingChain",
                    "M_RavenBeast_SlashCombo", "M_RavenBeast_RushCombo", "M_RavenBeast_ChainSpin",
                    "M_RavenBeast_ColonySlash", "M_RavenBeast_ColonyCombo", "M_RavenBeast_Dash",
                },
                combat = {
                    approach = 220,
                    groups = {
                        {range = 640, weight = 30, skills = {"M_RavenBeast_SlashCombo"}},
                        {range = 640, weight = 25, skills = {"M_RavenBeast_RushCombo"}},
                        {range = 640, weight = 25, skills = {"M_RavenBeast_SwingChain"}},
                        {range = 640, weight = 20, skills = {"M_RavenBeast_ColonyCombo"}},
                    },
                    dash = {
                        skill = "M_RavenBeast_Dash", min_range = 640, max_range = 1000,
                        cooldown = 5, first_delay = 0.5,
                    },
                },
                runSpeed = 580,
                catchSpeed = 800,
            },
        },
    },
    scarlet = {
        id = "scarlet",
        name = {zh = "红莲", en = "Scarlet"},
        slotAngle = 180,
        slotRadius = 300,
        defaultForm = "boss",
        forms = {
            {
                form = "boss",
                name = {zh = "红莲", en = "Scarlet"},
                characterId = 59610,
                characterRow = "M_Scarlet",
                classPath = "/Game/DLC_2/Art/Character/Monster/CH_M_NA_961/Blueprints/CH_M_NA_961_Blueprint.CH_M_NA_961_Blueprint_C",
                className = "CH_M_NA_961_Blueprint_C",
                dlc = 3596190,
                experimental = false,
                boss = true,
                skills = {
                    "M_Scarlet_Swing", "M_Scarlet_SwingFast", "M_Scarlet_SwingTriple", "M_Scarlet_SwingCombo", "M_Scarlet_Stinger",
                    "M_Scarlet_AreaSlash", "M_Scarlet_BlinkCut", "M_Scarlet_AirDashCut", "M_Scarlet_KickStamp", "M_Scarlet_JumpStampSlash",
                },
                combat = {
                    approach = 200,
                    groups = {
                        {range = 640, weight = 15, skills = {"M_Scarlet_SwingCombo"}},
                        {range = 640, weight = 15, skills = {"M_Scarlet_SwingTriple"}},
                        {range = 640, weight = 12, skills = {"M_Scarlet_AreaCombo"}},
                        {range = 640, weight = 12, skills = {"M_Scarlet_BlinkCombo"}},
                        {range = 640, weight = 10, skills = {"M_Scarlet_AreaSlash"}},
                        {range = 640, weight = 10, skills = {"M_Scarlet_BlinkCut"}},
                        {range = 640, weight = 8, skills = {"M_Scarlet_AirDashCut"}},
                        {range = 640, weight = 6, skills = {"M_Scarlet_JumpStampSlash"}},
                        {range = 640, weight = 6, skills = {"M_Scarlet_KickStamp"}},
                        {range = 640, weight = 6, skills = {"M_Scarlet_Stinger"}},
                    },
                    dash = {
                        skill = "M_Scarlet_SwingApproach", min_range = 640, max_range = 1000,
                        cooldown = 4, first_delay = 0.5,
                    },
                },
                runSpeed = 660,
                catchSpeed = 980,
            },
        },
    },
}

-- A numbered native chain can run only from its opener through the first
-- missing step. A later hit still participates if another complete group starts with it.
function Roster.playableSkills(def, skills)
    local groups = def.combat and def.combat.groups
    if not groups then return skills end
    local approved, chained, usable = {}, {}, {}
    for _, name in ipairs(skills) do approved[name] = true end
    for _, group in ipairs(groups) do
        local connected = true
        for _, name in ipairs(group.skills) do
            chained[name] = true
            connected = connected and approved[name]
            if connected then usable[name] = true end
        end
    end
    if def.combat.dash then usable[def.combat.dash.skill] = true end
    local filtered = {}
    for _, name in ipairs(skills) do
        if not chained[name] or usable[name] then filtered[#filtered + 1] = name end
    end
    return filtered
end

function Roster.select(id, form)
    local companion = Roster[id]
    if type(companion) ~= "table" or companion.id ~= id then return nil end
    if form == nil then form = companion.defaultForm end
    for _, definition in ipairs(companion.forms) do
        if definition.form == form then return definition end
    end
end

for _, id in ipairs(Roster.order) do
    local companion = Roster[id]
    for _, definition in ipairs(companion.forms) do
        definition.id = id
        definition.slotAngle = companion.slotAngle
        definition.slotRadius = companion.slotRadius
    end
    -- Keep the default native fields available to callers that expect the flat roster.
    setmetatable(companion, {__index = assert(Roster.select(id))})
end

return Roster
