-- Reversible attenuation of companion knockback MoveAliases and poise-piercing HitLevels.
-- Impact.new(env, log, handoff?) tracks active SkillTable and SkillResultTable snapshots per characterRow.
-- :sync(wantedRows, maxEdits?) applies or restores up to maxEdits rows within a game-thread budget.
-- :restoreAll() synchronously reverts all active edits before soft reload or mod unload.
local Override = require("sc_table_override")

local Impact = {}
Impact.__index = Impact

local SKILL_PATH = "/Game/Local/Data/SkillTable.SkillTable"
local RESULT_PATH = "/Game/Local/Data/SkillResultTable.SkillResultTable"
local SKILL_FIELDS = {{"HitLevel"}}
local RESULT_FIELDS = {
    {"ResultTargetCommonMoveAlias", "name"},
    {"HitLevelResultTargetCommonMoveAlias", "name"},
    {"ResultTargetGroggyMoveAlias", "name"},
    {"HitLevelResultTargetGroggyMoveAlias", "name"},
    {"ResultTargetDownMoveAlias", "name"},
    {"HitLevelResultTargetDownMoveAlias", "name"},
}
local SKILL_ZERO = {HitLevel = 0}
local RESULT_NONE = {
    ResultTargetCommonMoveAlias = "None",
    HitLevelResultTargetCommonMoveAlias = "None",
    ResultTargetGroggyMoveAlias = "None",
    HitLevelResultTargetGroggyMoveAlias = "None",
    ResultTargetDownMoveAlias = "None",
    HitLevelResultTargetDownMoveAlias = "None",
}

-- Verified against cooked SkillTable.uasset and SkillResultTable.uasset in build 26123051.
local PROFILES = {
    N_TachyNPC = {
        skills = {
            "N_TachyNPC_LightAttack01", "N_TachyNPC_LightAttack02", "N_TachyNPC_LightAttack03", "N_TachyNPC_LightAttack04",
            "N_TachyNPC_StrongAttack01", "N_TachyNPC_StrongAttack02", "N_TachyNPC_StrongAttack03", "N_TachyNPC_SlashChain",
        },
        hits = {
            "N_TachyNPC_SlashChain_Hit1", "N_TachyNPC_SlashChain_Hit2", "N_TachyNPC_SlashChain_Hit3",
            "N_TachyNPC_SlashChain_Hit4", "N_TachyNPC_SlashChain_Hit5",
        },
    },
    M_Tachy = {
        skills = {
            "M_Tachy_Swing", "M_Tachy_ComboAttack", "M_Tachy_StrongSlash", "M_Tachy_StrongSlash_2",
            "M_Tachy_ChainSpin", "M_Tachy_SwingRushChain", "M_Tachy_FlyStamp", "M_Tachy_DashSlash",
        },
        hits = {
            "M_Tachy_ChainSpin_Hit1", "M_Tachy_ChainSpin_Hit2", "M_Tachy_ChainSpin_Hit3", "M_Tachy_ChainSpin_Hit4",
            "M_Tachy_ComboAttack_Hit1", "M_Tachy_ComboAttack_Hit2", "M_Tachy_ComboAttack_Hit3", "M_Tachy_ComboAttack_Hit4",
            "M_Tachy_ComboAttack_Hit5", "M_Tachy_ComboAttack_Hit6", "M_Tachy_DashSlash_Hit1", "M_Tachy_FlyStamp_Hit1",
            "M_Tachy_StrongSlash_2_Hit1", "M_Tachy_StrongSlash_2_Hit2", "M_Tachy_StrongSlash_2_Hit3",
            "M_Tachy_StrongSlash_3_Hit1", "M_Tachy_StrongSlash_3_Hit2", "M_Tachy_StrongSlash_3_Hit3",
            "M_Tachy_StrongSlash_Hit1", "M_Tachy_StrongSlash_Hit2", "M_Tachy_StrongSlash_Hit3",
            "M_Tachy_SwingRushChain_Hit1", "M_Tachy_SwingRushChain_Hit2", "M_Tachy_SwingRushChain_Hit3",
            "M_Tachy_SwingRushChain_Hit4", "M_Tachy_SwingRushChain_Hit5", "M_Tachy_Swing_Hit1",
        },
    },
    M_Raven = {
        skills = {
            "M_Raven_Slash", "M_Raven_SlashChain", "M_Raven_SlashCombo", "M_Raven_SlashChainCombo", "M_Raven_MoveCombo",
            "M_Raven_ChaseCombo", "M_Raven_BurstSpinCombo", "M_Raven_BurstAreaSlash", "M_Raven_SwordAuraCombo",
        },
        hits = {
            "M_Raven_BurstAreaSlash_Hit1", "M_Raven_BurstAreaSlash_Hit2",
            "M_Raven_BurstSpinCombo_Hit1", "M_Raven_BurstSpinCombo_Hit2", "M_Raven_BurstSpinCombo_Hit3",
            "M_Raven_BurstSpinCombo_Hit4", "M_Raven_BurstSpinCombo_Hit5",
            "M_Raven_ChaseCombo_Hit1", "M_Raven_ChaseCombo_Hit2", "M_Raven_ChaseCombo_Hit3", "M_Raven_ChaseCombo_Hit4",
            "M_Raven_MoveCombo_Hit1", "M_Raven_MoveCombo_Hit2", "M_Raven_MoveCombo_Hit3",
            "M_Raven_SlashChainCombo_Hit1", "M_Raven_SlashChainCombo_Hit2", "M_Raven_SlashChainCombo_Hit3",
            "M_Raven_SlashChainCombo_Hit4", "M_Raven_SlashChainCombo_Hit5", "M_Raven_SlashChainCombo_Hit6",
            "M_Raven_SlashChainCombo_Hit7", "M_Raven_SlashChainCombo_Hit8",
            "M_Raven_SlashChain_Hit1", "M_Raven_SlashChain_Hit2",
            "M_Raven_SlashCombo_Hit1", "M_Raven_SlashCombo_Hit2", "M_Raven_SlashCombo_Hit3",
            "M_Raven_SlashCombo_Hit4", "M_Raven_SlashCombo_Hit5", "M_Raven_Slash_Hit1",
            "M_Raven_SwordAuraCombo_Projectile1_Hit1", "M_Raven_SwordAuraCombo_Projectile2_Hit1",
            "M_Raven_SwordAuraCombo_Projectile3_Hit1",
        },
    },
    M_RavenBeast = {
        skills = {
            "M_RavenBeast_Swing", "M_RavenBeast_SwingDouble", "M_RavenBeast_SwingChain",
            "M_RavenBeast_SlashCombo", "M_RavenBeast_RushCombo", "M_RavenBeast_ChainSpin",
            "M_RavenBeast_ColonySlash", "M_RavenBeast_ColonyCombo", "M_RavenBeast_Dash",
        },
        hits = {
            "M_RavenBeast_ChainSpin_Hit1", "M_RavenBeast_ChainSpin_Hit2", "M_RavenBeast_ChainSpin_Hit3",
            "M_RavenBeast_ChainSpin_Hit4", "M_RavenBeast_ChainSpin_Hit5",
            "M_RavenBeast_ColonyCombo_Hit1", "M_RavenBeast_ColonyCombo_Hit2", "M_RavenBeast_ColonyCombo_Hit3",
            "M_RavenBeast_ColonyCombo_Hit4", "M_RavenBeast_ColonyCombo_Hit5", "M_RavenBeast_ColonyCombo_Hit6",
            "M_RavenBeast_ColonyCombo_Hit7",
            "M_RavenBeast_ColonySlash_Hit1", "M_RavenBeast_ColonySlash_Hit2", "M_RavenBeast_ColonySlash_Hit3",
            "M_RavenBeast_Dash_Hit1",
            "M_RavenBeast_RushCombo_Hit1", "M_RavenBeast_RushCombo_Hit2", "M_RavenBeast_RushCombo_Hit3",
            "M_RavenBeast_RushCombo_Hit4", "M_RavenBeast_RushCombo_Hit5", "M_RavenBeast_RushCombo_Hit6",
            "M_RavenBeast_RushCombo_Hit7",
            "M_RavenBeast_SlashCombo_Hit1", "M_RavenBeast_SlashCombo_Hit2", "M_RavenBeast_SlashCombo_Hit3",
            "M_RavenBeast_SlashCombo_Hit4", "M_RavenBeast_SlashCombo_Hit5",
            "M_RavenBeast_SwingChain_Hit1", "M_RavenBeast_SwingChain_Hit2", "M_RavenBeast_SwingChain_Hit3",
            "M_RavenBeast_SwingChain_Hit4",
            "M_RavenBeast_SwingDouble_Hit1", "M_RavenBeast_SwingDouble_Hit2", "M_RavenBeast_Swing_Hit1",
        },
    },
    M_Scarlet = {
        skills = {
            "M_Scarlet_Swing", "M_Scarlet_SwingFast", "M_Scarlet_SwingTriple", "M_Scarlet_SwingCombo", "M_Scarlet_Stinger",
            "M_Scarlet_AreaSlash", "M_Scarlet_AreaCombo", "M_Scarlet_BlinkCut", "M_Scarlet_BlinkCombo",
            "M_Scarlet_AirDashCut", "M_Scarlet_KickStamp", "M_Scarlet_JumpStampSlash", "M_Scarlet_SwingApproach",
        },
        hits = {
            "M_Scarlet_AirDashCut_Hit1", "M_Scarlet_AirDashCut_Hit2", "M_Scarlet_AirDashCut_Hit3", "M_Scarlet_AirDashCut_Hit4",
            "M_Scarlet_AreaCombo_Hit1", "M_Scarlet_AreaCombo_Hit2", "M_Scarlet_AreaCombo_Hit3", "M_Scarlet_AreaCombo_Hit4",
            "M_Scarlet_AreaCombo_Hit5", "M_Scarlet_AreaCombo_Hit6", "M_Scarlet_AreaCombo_Hit7",
            "M_Scarlet_AreaSlash_Hit1",
            "M_Scarlet_BlinkCombo_Hit1", "M_Scarlet_BlinkCombo_Hit2", "M_Scarlet_BlinkCombo_Hit3",
            "M_Scarlet_BlinkCombo_Hit4", "M_Scarlet_BlinkCombo_Hit5", "M_Scarlet_BlinkCombo_Hit6",
            "M_Scarlet_BlinkCombo_Hit7", "M_Scarlet_BlinkCombo_Hit8", "M_Scarlet_BlinkCombo_Hit9",
            "M_Scarlet_BlinkCut_Hit1",
            "M_Scarlet_JumpStampSlash_Hit1", "M_Scarlet_JumpStampSlash_Hit2", "M_Scarlet_JumpStampSlash_Hit3",
            "M_Scarlet_JumpStampSlash_Hit4", "M_Scarlet_JumpStampSlash_Hit5",
            "M_Scarlet_KickStamp_Hit1", "M_Scarlet_KickStamp_Hit2",
            "M_Scarlet_Stinger_Hit1", "M_Scarlet_Stinger_Hit2", "M_Scarlet_Stinger_Hit3",
            "M_Scarlet_Stinger_Hit4", "M_Scarlet_Stinger_Hit5",
            "M_Scarlet_SwingApproach_Hit1", "M_Scarlet_SwingApproach_Hit2", "M_Scarlet_SwingApproach_Hit3",
            "M_Scarlet_SwingApproach_Hit4",
            "M_Scarlet_SwingCombo_Hit1", "M_Scarlet_SwingCombo_Hit2", "M_Scarlet_SwingCombo_Hit3",
            "M_Scarlet_SwingCombo_Hit4", "M_Scarlet_SwingCombo_Hit5",
            "M_Scarlet_SwingFast_Hit1", "M_Scarlet_SwingFast_Hit2", "M_Scarlet_SwingFast_Hit3", "M_Scarlet_SwingFast_Hit4",
            "M_Scarlet_SwingTriple_Hit1", "M_Scarlet_SwingTriple_Hit2", "M_Scarlet_SwingTriple_Hit3",
            "M_Scarlet_Swing_Hit1",
        },
    },
}

local ORDER = {"N_TachyNPC", "M_Tachy", "M_Raven", "M_RavenBeast", "M_Scarlet"}
local DEFAULT_STEP_BUDGET = 16
local STEP_CLOCK_BUDGET = 0.0012
local RETRY_COOLDOWN = 2.0

local function validTable(data)
    if not data then return false end
    local ok, alive = pcall(function() return data:IsValid() end)
    return ok and alive == true
end

function Impact.new(env, log, handoff)
    return setmetatable({
        env = env or _G,
        log = log,
        active = handoff and handoff.active or {},
        disabled = {},
        retryAt = -math.huge,
    }, Impact)
end

function Impact:primeTables(skillData, resultData)
    if validTable(skillData) then self.skillData = skillData end
    if validTable(resultData) then self.resultData = resultData end
end

function Impact:handoff()
    return {active = self.active}
end

function Impact:hasPending()
    return next(self.active) ~= nil
end

function Impact:hasIncompleteWork()
    for _, state in pairs(self.active) do
        if state.restoring or state.cursor <= #state.plan then return true end
    end
    return false
end

function Impact:resetWorld()
    self.disabled = {}
    self.retryAt = -math.huge
end

-- Resolve at most one uncached DataTable per pump when incremental = true so cold GUObjectArray
-- lookups never stack in the same pump or repeat at 10Hz on failure.
local function openTables(self, now, incremental)
    if now < (self.retryAt or -math.huge) then return nil, "cooldown" end
    local hadSkill = validTable(self.skillData)
    if not hadSkill then
        local okSkill, skillData = pcall(Override.data, self.env, SKILL_PATH, self.skillData)
        if not okSkill or not validTable(skillData) then
            self.retryAt = now + RETRY_COOLDOWN
            return nil, tostring(skillData)
        end
        self.skillData = skillData
        if incremental and not validTable(self.resultData) then
            return nil, "warming"
        end
    end
    local hadResult = validTable(self.resultData)
    if not hadResult then
        local okResult, resultData = pcall(Override.data, self.env, RESULT_PATH, self.resultData)
        if not okResult or not validTable(resultData) then
            self.retryAt = now + RETRY_COOLDOWN
            return nil, tostring(resultData)
        end
        self.resultData = resultData
        if incremental then
            return nil, "warming"
        end
    end
    return self.skillData, self.resultData
end

local function buildPlan(profile)
    local plan = {}
    for _, key in ipairs(profile.skills) do
        plan[#plan + 1] = {kind = "skill", key = key}
    end
    for _, key in ipairs(profile.hits) do
        plan[#plan + 1] = {kind = "hit", key = key}
    end
    return plan
end

function Impact:sync(wantedRows, maxEdits)
    local budget = maxEdits or DEFAULT_STEP_BUDGET
    local started = os.clock()
    local work = 0

    local needAnyRestore = false
    for _, rowKey in ipairs(ORDER) do
        local state = self.active[rowKey]
        if state then
            if not wantedRows or not wantedRows[rowKey] then
                state.restoring = true
            end
            if state.restoring then needAnyRestore = true end
        end
    end

    local skillData, resultData
    if needAnyRestore then
        local err
        skillData, resultData = openTables(self, started, maxEdits == nil)
        if not skillData then
            err = resultData
            if err == "warming" then return true, "partial" end
            if err ~= "cooldown" and self.log then
                self.log:write("impact_restore_tables", "Impact restore deferred: " .. tostring(err))
            end
            return false, err
        end
        for _, rowKey in ipairs(ORDER) do
            local state = self.active[rowKey]
            if state and state.restoring then
                local edits = state.edits
                while #edits > 0 do
                    local edit = edits[#edits]
                    edit.data = edit.path == SKILL_PATH and skillData or resultData
                    local ok, reason = Override.restore(self.env, edit)
                    if not ok then
                        self.retryAt = started + RETRY_COOLDOWN
                        if self.log then
                            self.log:write("impact_restore:" .. rowKey,
                                "Impact restore deferred (" .. rowKey .. "): " .. tostring(reason))
                        end
                        return false, reason
                    end
                    edits[#edits] = nil
                    work = work + 1
                    if work >= budget or os.clock() - started >= STEP_CLOCK_BUDGET then return true, "partial" end
                end
                self.active[rowKey] = nil
            end
        end
    end

    if not wantedRows then return true, "ok" end

    for _, rowKey in ipairs(ORDER) do
        local profile = PROFILES[rowKey]
        if wantedRows[rowKey] and profile and not self.disabled[rowKey] then
            local state = self.active[rowKey]
            if not state then
                state = {plan = buildPlan(profile), cursor = 1, edits = {}}
                self.active[rowKey] = state
            end
            if state.cursor <= #state.plan then
                if not skillData then
                    local err
                    skillData, resultData = openTables(self, started, maxEdits == nil)
                    if not skillData then
                        err = resultData
                        if #state.edits == 0 then self.active[rowKey] = nil end
                        if err == "warming" then return true, "partial" end
                        if err ~= "cooldown" and self.log then
                            self.log:write("impact_open:" .. rowKey,
                                "Impact attenuation unavailable (" .. rowKey .. "): " .. tostring(err))
                        end
                        return false, err
                    end
                end
                while state.cursor <= #state.plan do
                    local item = state.plan[state.cursor]
                    state.cursor = state.cursor + 1
                    local path = item.kind == "skill" and SKILL_PATH or RESULT_PATH
                    local data = item.kind == "skill" and skillData or resultData
                    local fields = item.kind == "skill" and SKILL_FIELDS or RESULT_FIELDS
                    local targetValues = item.kind == "skill" and SKILL_ZERO or RESULT_NONE
                    local ok, editOrErr = pcall(function()
                        local edit = Override.snapshot(path, data, item.key, fields)
                        Override.apply(self.env, edit, targetValues)
                        return edit
                    end)
                    if ok and editOrErr then
                        if next(editOrErr.applied) ~= nil then
                            state.edits[#state.edits + 1] = editOrErr
                        end
                    elseif self.log then
                        self.log:write("impact_row:" .. item.key,
                            "Impact row skipped (" .. item.key .. "): " .. tostring(editOrErr))
                    end
                    work = work + 1
                    if work >= budget or os.clock() - started >= STEP_CLOCK_BUDGET then return true, "partial" end
                end
            end
        end
    end
    return true, "ok"
end

function Impact:restoreAll()
    if next(self.active) == nil then return true, "ok" end
    local now = os.clock()
    -- Resolve each DataTable at most once across all active edits so map teardown never runs
    -- hundreds of sequential GUObjectArray StaticFindObject scans in a single frame.
    local skillData, resultData = openTables(self, -math.huge, false)
    if not skillData then
        self.retryAt = now + RETRY_COOLDOWN
        return false, resultData
    end
    local allOk, firstReason = true, nil
    for _, rowKey in ipairs(ORDER) do
        local state = self.active[rowKey]
        if state then
            local edits = state.edits
            for i = #edits, 1, -1 do
                local edit = edits[i]
                edit.data = edit.path == SKILL_PATH and skillData or resultData
                local ok, reason = Override.restore(self.env, edit)
                if ok then
                    table.remove(edits, i)
                else
                    allOk = false
                    firstReason = firstReason or reason
                end
            end
            if #edits == 0 then
                self.active[rowKey] = nil
            else
                state.restoring = true
            end
        end
    end
    if not allOk then self.retryAt = now + RETRY_COOLDOWN end
    return allOk, firstReason or "ok"
end

return Impact
