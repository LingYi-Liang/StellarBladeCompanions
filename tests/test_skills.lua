package.path = "runtime/Scripts/?.lua;" .. package.path

local Skills = require("sc_skills")
local NO = "None"

local function fname(text)
    return {ToString = function() return text end}
end

local function array(...)
    local values = {...}
    return setmetatable({GetArrayNum = function() return #values end}, {__index = function(_, key)
        assert(math.type(key) == "integer" and key >= 1 and key <= #values, "invalid TArray index")
        return values[key]
    end})
end

local function skill(first)
    return {
        TargetFilterAlias = fname("Enemy"), LockOnOverrideTargetFilterAlias = fname(NO),
        ZoneEventActorTargetFilterAlias = NO, FirstSkillActiveAlias = fname(first), JustSkillActiveAlias = NO,
        NextSkillBranchStep = NO, FirstActiveStepByEffectArray = array(),
    }
end

local function step()
    return {
        OverrideTargetFilterAlias = fname(NO), ActionAssistTargetFilter = NO,
        UsableNonTargetProjectileAliasArray = array(), UsableTargetProjectileAliasArray = array(),
        NextStepAlias = NO, NextStepAliasWhenParry = NO, NextStepAliasWhenJustParry = NO,
        NextStepAliasWhenPerfectParry = NO, NextStepAliasWhenSuperParry = NO, NextStepAliasWhenGuard = NO,
        NextStepAliasWhenBreakGuard = NO, NextStepAliasWhenCancel = NO, NextStepAliasWhenHit = NO,
        NextStepAliasWhenPerfectHit = NO, NextStepAliasWhenHoldRelease = NO,
        NextStepAliasWhenHoldAndDualSenseTriggerEffectWeaponFired = NO, NextStepAliasWhenAttacked = NO,
        NextStepAliasWhenNoTarget = NO, NextStepAliasWhenLinkBreak = NO, NextStepAliasWhenInvalidItemConsume = NO,
        NextStepCheckEffectJsonArray = array(), EndConditionArray = array(),
    }
end

local function fixture()
    local spec = {id = "fixture", skills = {"N_Test_Slash", "N_Test_Pierce", "N_Test_Slash_Heavy"}}
    local skills = {}
    local steps = {}
    for _, name in ipairs(spec.skills) do
        skills[name], steps[name .. "_Hit1"] = skill(name .. "_Hit1"), step()
    end
    local filters = {Enemy = {TargetType = 5}, EnemyWide = {TargetType = "ESBTargetActor::Target_Enemy"},
        Ally_2DCircle = {TargetType = 3}, All = {TargetType = 6}}
    local reads, messages = {}, {}
    local live = {SkillTable = true, SkillActiveStepTable = true, TargetFilterTable = true}
    local function dataTable(kind, rows)
        return {
            IsValid = function() return live[kind] end,
            FindRow = function(_, name)
                assert(live[kind], "invalid UObject was dereferenced")
                reads[#reads + 1] = kind .. ":" .. name
                return rows[name]
            end,
            GetRowNames = function()
                assert(live[kind], "invalid UObject was dereferenced")
                reads[#reads + 1] = kind .. ":names"
                local names = {}
                for name in pairs(rows) do names[#names + 1] = fname(name) end
                return names
            end,
        }
    end
    local tables = {
        SkillTable = dataTable("SkillTable", skills),
        SkillActiveStepTable = dataTable("SkillActiveStepTable", steps),
        TargetFilterTable = dataTable("TargetFilterTable", filters),
    }
    local env = {StaticFindObject = function(path)
        local kind = assert(path:match("^/Game/Local/Data/(%w+)%."))
        assert(path == "/Game/Local/Data/" .. kind .. "." .. kind)
        reads[#reads + 1] = kind
        return tables[kind]
    end}
    local log = {write = function(_, key, message) messages[key] = message end}
    return spec, skills, steps, filters, reads, messages, env, log, live
end

do
    local spec, skills, steps, _, reads, messages, env, log = fixture()
    local first = steps.N_Test_Slash_Hit1
    first.NextStepAliasWhenHit = "SharedStep"
    steps.SharedStep = step()
    steps.SharedStep.NextStepAlias = "N_Test_Slash_Hit1"
    steps.SharedStep.OverrideTargetFilterAlias = "EnemyWide"
    steps.N_Test_Slash_Heavy_Hit1.OverrideTargetFilterAlias = "Ally_2DCircle"
    skills.N_Test_Pierce.LockOnOverrideTargetFilterAlias = "EnemyWide"
    skills.N_Test_Pierce.ZoneEventActorTargetFilterAlias = "EnemyWide"

    local audit = Skills.new(env, log)
    local approved = audit:audit(spec)
    assert(table.concat(approved, ",") == "N_Test_Slash,N_Test_Pierce")
    assert(messages["skill-audit:N_Test_Slash_Heavy"]:find("non-enemy", 1, true))
    assert(messages["skill-audit:fixture"]:find("2/3 approved", 1, true))
    local trace = table.concat(reads, ",")
    assert(trace:find("SkillActiveStepTable:SharedStep", 1, true))
    assert(trace:find("TargetFilterTable:EnemyWide", 1, true))
    local count = #reads
    steps.SharedStep.OverrideTargetFilterAlias = "All"
    assert(audit:audit(spec) == approved and #reads == count)
    assert(table.concat(Skills.new(env, log):audit(spec)) == "N_Test_Pierce")
    assert(#audit:audit({id = "different", skills = {"N_Test_Slash"}}) == 0)
end

for _, case in ipairs({
    {field = "TargetFilterAlias", value = NO, expected = "missing filter"},
    {field = "LockOnOverrideTargetFilterAlias", value = "Ally_2DCircle", expected = "non-enemy filter"},
    {field = "ZoneEventActorTargetFilterAlias", value = "AbsentFilter", expected = "row unavailable"},
    {field = "ZoneEventActorTargetFilterAlias", expected = "unreadable name"},
    {field = "FirstSkillActiveAlias", value = NO, expected = "missing first step"},
    {field = "JustSkillActiveAlias", value = "AbsentJustStep", expected = "row unavailable"},
    {field = "NextSkillBranchStep", value = "AbsentBranchStep", expected = "row unavailable"},
}) do
    local spec, skills, _, _, _, messages, env, log = fixture()
    skills.N_Test_Pierce[case.field] = case.value
    assert(table.concat(Skills.new(env, log):audit(spec), ",") == "N_Test_Slash,N_Test_Slash_Heavy")
    assert(messages["skill-audit:N_Test_Pierce"]:find(case.expected, 1, true))
end

do
    local spec, skills, steps, _, _, messages, env, log = fixture()
    local check = {SkillActiveStepAlias = fname("LinkedFirstStep")}
    local remote = {type = function() return "RemoteUnrealParam" end, get = function() return check end}
    skills.N_Test_Slash.FirstActiveStepByEffectArray = array(remote)
    steps.LinkedFirstStep = step()
    steps.LinkedFirstStep.NextStepCheckEffectJsonArray = array({NextStepAlias = "EndStep"})
    steps.EndStep = step()
    steps.EndStep.EndConditionArray = array({NextStepAlias = "InvalidHit"})
    steps.InvalidHit = step()
    steps.InvalidHit.ActionAssistTargetFilter = "Ally_2DCircle"
    local extra = step()
    extra.OverrideTargetFilterAlias = "All"
    steps.N_Test_Pierce_Hit2 = extra
    steps.N_Test_Slash_Heavy_Hit1.UsableTargetProjectileAliasArray = array(fname("Fixture_Projectile"))
    assert(#Skills.new(env, log):audit(spec) == 0)
    assert(messages["skill-audit:N_Test_Slash"]:find("InvalidHit.ActionAssistTargetFilter", 1, true))
    assert(messages["skill-audit:N_Test_Pierce"]:find("N_Test_Pierce_Hit2.OverrideTargetFilterAlias", 1, true))
    assert(messages["skill-audit:N_Test_Slash_Heavy"]:find("unverified projectile targeting", 1, true))
end

do
    local spec, skills, _, filters, reads, messages, env, log, live = fixture()
    live.SkillActiveStepTable = false
    local audit = Skills.new(env, log)
    assert(#audit:audit(spec) == 0 and not table.concat(reads):find(":", 1, true))
    assert(messages["skill-audit:fixture"]:find("table unavailable", 1, true))
    live.SkillActiveStepTable = true
    assert(#audit:audit(spec) == 3)
    filters.Enemy.TargetType = 6
    assert(#Skills.new(env, log):audit(spec) == 0)
    assert(messages["skill-audit:fixture"]:find("Enemy filter could not be confirmed", 1, true))
    filters.Enemy.TargetType = 5
    assert(#Skills.new(env, log):audit(spec) == 3)
    skills.N_Test_Pierce = nil
    assert(#Skills.new(env, log):audit(spec) == 2)
end

do
    local spec, _, _, _, _, _, env, log = fixture()
    spec.characterRow = "Human"
    local otherForm = {id = spec.id, characterRow = "Beast", skills = {}}
    local audit = Skills.new(env, log)
    assert(#audit:audit(spec) > 0 and #audit:audit(otherForm) == 0)
end

do
    local spec, skills, steps, _, reads, messages, env, log = fixture()
    spec.combat = {
        groups = {{skills = {"N_Test_Slash", "N_Test_Combo", "N_Test_Missing", "N_Test_Blink"}}},
        dash = {skill = "N_Test_Dash"},
    }
    for _, name in ipairs({"N_Test_Combo", "N_Test_Blink", "N_Test_Dash"}) do
        skills[name], steps[name .. "_Hit1"] = skill(name .. "_Hit1"), step()
    end
    steps.N_Test_Blink_Hit2 = step()
    steps.N_Test_Blink_Hit2.OverrideTargetFilterAlias = "All"

    local approved = Skills.new(env, log):audit(spec)
    assert(table.concat(approved, ",") == "N_Test_Slash,N_Test_Pierce,N_Test_Slash_Heavy,N_Test_Combo,N_Test_Dash")
    assert(messages["skill-audit:N_Test_Missing"]:find("row unavailable", 1, true))
    assert(messages["skill-audit:N_Test_Blink"]:find("N_Test_Blink_Hit2.OverrideTargetFilterAlias", 1, true))
    assert(messages["skill-audit:fixture"]:find("5/7 approved", 1, true))
    local count = 0
    for _, read in ipairs(reads) do
        if read == "SkillTable:N_Test_Slash" then count = count + 1 end
    end
    assert(count == 1 and #spec.skills == 3)
end

print("skills ok")

-- A cold step table is indexed across pumps; all filtering still uses live rows.
do
    local spec, _, steps, _, _, _, env, log = fixture()
    local mainThread = coroutine.running()
    local lookup, write = env.StaticFindObject, log.write
    env.StaticFindObject = function(path)
        assert(coroutine.running() == mainThread, "UE4SS lookup escaped its registered state")
        return lookup(path)
    end
    log.write = function(...)
        assert(coroutine.running() == mainThread, "UE4SS logging escaped its registered state")
        return write(...)
    end
    for i = 1, 2048 do steps["Other_Unit_Skill" .. i] = step() end
    local audit = Skills.new(env, log)
    local approved, polls
    for i = 1, 100 do
        approved = audit:prepare(spec)
        if approved then polls = i; break end
    end
    assert(polls and polls > 1 and #approved == 3)
    assert(audit:prepare(spec) == approved)
end
