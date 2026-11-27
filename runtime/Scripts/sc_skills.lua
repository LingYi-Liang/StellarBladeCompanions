-- Skills.new(env, log):audit(definition) returns verified legacy and combat skill names.
-- Call once before spawning a character in the session, or when reclaiming it on startup.
-- The cache holds Lua values only. Do not write to the game's data tables.
local Skills = {}
Skills.__index = Skills

local SKILLS = "/Game/Local/Data/SkillTable.SkillTable"
local STEPS = "/Game/Local/Data/SkillActiveStepTable.SkillActiveStepTable"
local FILTERS = "/Game/Local/Data/TargetFilterTable.TargetFilterTable"

-- FSBSkillActiveStepTableProperty in the build 26123051 SDK.
local NEXT_STEPS = {
    "NextStepAlias", "NextStepAliasWhenParry", "NextStepAliasWhenJustParry",
    "NextStepAliasWhenPerfectParry", "NextStepAliasWhenSuperParry", "NextStepAliasWhenGuard",
    "NextStepAliasWhenBreakGuard", "NextStepAliasWhenCancel", "NextStepAliasWhenHit",
    "NextStepAliasWhenPerfectHit", "NextStepAliasWhenHoldRelease",
    "NextStepAliasWhenHoldAndDualSenseTriggerEffectWeaponFired", "NextStepAliasWhenAttacked",
    "NextStepAliasWhenNoTarget", "NextStepAliasWhenLinkBreak", "NextStepAliasWhenInvalidItemConsume",
}

local function need(condition, reason)
    if not condition then error(reason, 0) end
    return condition
end

local function openTable(env, path)
    local data = env.StaticFindObject(path)
    return need(data and data:IsValid() and data, "table unavailable: " .. path)
end

local function findRow(data, name)
    need(data:IsValid(), "table became unavailable")
    local row = need(data:FindRow(name), "row unavailable: " .. name)
    if type(row.IsValid) == "function" then
        need(row:IsValid(), "invalid row: " .. name)
    end
    return row
end

local function readName(value, field)
    if type(value) == "table" or type(value) == "userdata" then value = value:ToString() end
    need(type(value) == "string", "unreadable name: " .. field)
    if value ~= "" and value:lower() ~= "none" then return value end
end

local function isEnemy(value)
    -- ESBTargetActor::Target_Enemy = 5. An unknown baseline cannot authorize a skill.
    return value == 5 or value == "5" or value == "Target_Enemy" or value == "ESBTargetActor::Target_Enemy"
end

local function checkFilter(data, value, field, required, checked)
    local alias = readName(value, field)
    if not alias then
        need(not required, "missing filter: " .. field)
        return
    end
    if not checked[alias] then
        local row = findRow(data, alias)
        need(isEnemy(row.TargetType), "non-enemy filter: " .. field .. " = " .. alias)
        checked[alias] = true
    end
end

local function arraySize(array, field)
    need(type(array) == "table" or type(array) == "userdata", "unreadable array: " .. field)
    local count = type(array.GetArrayNum) == "function" and array:GetArrayNum() or #array
    return need(math.tointeger(count) and count >= 0 and count, "invalid array size: " .. field)
end

local function queueLinks(queue, row, arrayField, nameField)
    local array = row[arrayField]
    for i = 1, arraySize(array, arrayField) do
        local link = need(array[i], "unreadable array element: " .. arrayField)
        local wrapper = type(link.type) == "function" and link:type()
        if wrapper == "LocalUnrealParam" or wrapper == "RemoteUnrealParam" then
            link = need(link:get(), "unreadable linked step: " .. arrayField)
        end
        local alias = readName(link[nameField], arrayField .. "." .. nameField)
        if alias then queue[#queue + 1] = alias end
    end
end

local function stepIndex(names, rosterSkills)
    local prefixes, result = {}, {}
    for _, name in ipairs(rosterSkills) do
        prefixes[#prefixes + 1] = {name = name, text = name:lower() .. "_"}
        result[name] = {}
    end
    table.sort(prefixes, function(a, b) return #a.text > #b.text end)
    for i = 1, #names do
        local name = need(readName(names[i], "step row name"), "empty step row name")
        local key = name:lower()
        for _, prefix in ipairs(prefixes) do
            if key:find(prefix.text, 1, true) == 1 then
                local list = result[prefix.name]
                list[#list + 1] = name
                break
            end
        end
    end
    return result
end

local function verifySkill(data, name, steps, checked)
    local skill = findRow(data.skills, name)
    checkFilter(data.filters, skill.TargetFilterAlias, "TargetFilterAlias", true, checked)
    checkFilter(data.filters, skill.LockOnOverrideTargetFilterAlias, "LockOnOverrideTargetFilterAlias", false, checked)
    checkFilter(data.filters, skill.ZoneEventActorTargetFilterAlias, "ZoneEventActorTargetFilterAlias", false, checked)

    -- Check the live equivalent of the legacy step map, plus any explicitly linked steps
    -- whose row names do not share the skill prefix.
    local queue = {need(readName(skill.FirstSkillActiveAlias, "FirstSkillActiveAlias"), "missing first step")}
    local just = readName(skill.JustSkillActiveAlias, "JustSkillActiveAlias")
    local branch = readName(skill.NextSkillBranchStep, "NextSkillBranchStep")
    if just then queue[#queue + 1] = just end
    if branch then queue[#queue + 1] = branch end
    queueLinks(queue, skill, "FirstActiveStepByEffectArray", "SkillActiveStepAlias")
    for _, alias in ipairs(steps) do queue[#queue + 1] = alias end

    local visited, cursor = {}, 1
    while cursor <= #queue do
        local alias = queue[cursor]
        cursor = cursor + 1
        local key = alias:lower()
        if not visited[key] then
            visited[key] = true
            local step = findRow(data.steps, alias)
            checkFilter(data.filters, step.OverrideTargetFilterAlias, alias .. ".OverrideTargetFilterAlias", false, checked)
            checkFilter(data.filters, step.ActionAssistTargetFilter, alias .. ".ActionAssistTargetFilter", false, checked)
            -- A projectile can select its own targets in a separate table.
            need(arraySize(step.UsableNonTargetProjectileAliasArray, "UsableNonTargetProjectileAliasArray") == 0
                and arraySize(step.UsableTargetProjectileAliasArray, "UsableTargetProjectileAliasArray") == 0,
                "unverified projectile targeting: " .. alias)
            for _, field in ipairs(NEXT_STEPS) do
                local nextAlias = readName(step[field], field)
                if nextAlias then queue[#queue + 1] = nextAlias end
            end
            queueLinks(queue, step, "NextStepCheckEffectJsonArray", "NextStepAlias")
            queueLinks(queue, step, "EndConditionArray", "NextStepAlias")
        end
    end
end

local function candidates(definition)
    local names, seen = {}, {}
    local function add(name)
        if seen[name] then return end
        seen[name] = true
        names[#names + 1] = name
    end
    for _, name in ipairs(definition.skills) do add(name) end
    local combat = definition.combat
    if combat then
        for _, group in ipairs(combat.groups) do
            for _, name in ipairs(group.skills) do add(name) end
        end
        if combat.dash then add(combat.dash.skill) end
    end
    return names
end

function Skills.new(env, log)
    return setmetatable({env = env or _G, log = log, verified = {}}, Skills)
end

function Skills:audit(definition)
    local id = definition.id
    local key = definition.characterRow or id
    if self.verified[key] then return self.verified[key] end
    local approved = {}
    self.verified[key] = approved
    local names = candidates(definition)
    if #names == 0 then return approved end

    local ok, data, bySkill = pcall(function()
        local tables = {
            skills = openTable(self.env, SKILLS), steps = openTable(self.env, STEPS), filters = openTable(self.env, FILTERS),
        }
        need(isEnemy(findRow(tables.filters, "Enemy").TargetType), "Enemy filter could not be confirmed")
        need(tables.steps:IsValid(), "step table became unavailable")
        local stepNames = tables.steps:GetRowNames()
        need(type(stepNames) == "table" and #stepNames > 0, "step row names unavailable")
        return tables, stepIndex(stepNames, names)
    end)
    if not ok then
        if self.log then self.log:write("skill-audit:" .. id, "Skill audit disabled " .. id .. ": " .. tostring(data)) end
        return approved
    end

    local checked = {Enemy = true}
    for _, name in ipairs(names) do
        local passed, reason = pcall(verifySkill, data, name, bySkill[name], checked)
        if passed then
            approved[#approved + 1] = name
        elseif self.log then
            self.log:write("skill-audit:" .. name, "Skill excluded " .. name .. ": " .. tostring(reason))
        end
    end
    if self.log then
        self.log:write("skill-audit:" .. id,
            ("Skill audit %s: %d/%d approved"):format(id, #approved, #names))
    end
    return approved
end

return Skills
