package.path = "runtime/Scripts/?.lua;" .. package.path

local Impact = require("sc_impact")

local function fname(text)
    return {ToString = function() return text end}
end

local function makeTable(rows)
    return {
        live = true,
        IsValid = function(self) return self.live end,
        FindRow = function(self, name)
            assert(self.live, "FindRow on invalid table")
            return rows[name]
        end,
    }
end

local function makeResultRow(id, common, groggy, down)
    return {
        ID = id,
        ResultTargetCommonMoveAlias = fname(common),
        HitLevelResultTargetCommonMoveAlias = fname(common),
        ResultTargetGroggyMoveAlias = fname(groggy or "None"),
        HitLevelResultTargetGroggyMoveAlias = fname(groggy or "None"),
        ResultTargetDownMoveAlias = fname(down or "None"),
        HitLevelResultTargetDownMoveAlias = fname(down or "None"),
    }
end

local function makeFixture()
    local f = {skillRows = {}, resultRows = {}}
    f.skillRows.M_Scarlet_SwingCombo = {ID = 96101, HitLevel = 2}
    f.skillRows.M_Scarlet_KickStamp = {ID = 96102, HitLevel = 2}
    f.skillRows.N_TachyNPC_LightAttack01 = {ID = 30101, HitLevel = 1}
    f.skillRows.N_TachyNPC_SlashChain = {ID = 30108, HitLevel = 0}

    f.resultRows.M_Scarlet_SwingCombo_Hit1 = makeResultRow(96201, "Hit_Back_050_100", "Hit_Back_080_300")
    f.resultRows.M_Scarlet_KickStamp_Hit1 = makeResultRow(96202, "Hit_Back_080_300", "Hit_Back_080_300", "Hit_Back_050_100")
    f.resultRows.N_TachyNPC_SlashChain_Hit5 = makeResultRow(30205, "Hit_Back_080_300")

    f.skillTable = makeTable(f.skillRows)
    f.resultTable = makeTable(f.resultRows)
    f.env = {
        FName = fname,
        StaticFindObject = function(path)
            if path:find("SkillTable.", 1, true) then return f.skillTable end
            if path:find("SkillResultTable.", 1, true) then return f.resultTable end
            return nil
        end,
    }
    f.impact = Impact.new(f.env)
    return f
end

-- nil wantedRows never mutates tables, and enabling applies bounded patches with full restoration.
do
    local f = makeFixture()
    f.impact:sync(nil)
    assert(f.skillRows.M_Scarlet_SwingCombo.HitLevel == 2)
    assert(f.resultRows.M_Scarlet_SwingCombo_Hit1.ResultTargetCommonMoveAlias:ToString() == "Hit_Back_050_100")

    for _ = 1, 8 do
        f.impact:sync({M_Scarlet = true, N_TachyNPC = true}, 16)
    end
    assert(f.skillRows.M_Scarlet_SwingCombo.HitLevel == 0)
    assert(f.skillRows.M_Scarlet_KickStamp.HitLevel == 0)
    assert(f.skillRows.N_TachyNPC_LightAttack01.HitLevel == 0)
    assert(f.resultRows.M_Scarlet_SwingCombo_Hit1.ResultTargetCommonMoveAlias:ToString() == "None")
    assert(f.resultRows.M_Scarlet_SwingCombo_Hit1.ResultTargetGroggyMoveAlias:ToString() == "None")
    assert(f.resultRows.M_Scarlet_KickStamp_Hit1.ResultTargetCommonMoveAlias:ToString() == "None")
    assert(f.resultRows.M_Scarlet_KickStamp_Hit1.ResultTargetDownMoveAlias:ToString() == "None")
    assert(f.resultRows.N_TachyNPC_SlashChain_Hit5.ResultTargetCommonMoveAlias:ToString() == "None")

    -- Removing M_Scarlet (e.g. mirror Boss encounter or companion dismissal) restores only M_Scarlet.
    f.impact:sync({N_TachyNPC = true}, 64)
    assert(f.skillRows.M_Scarlet_SwingCombo.HitLevel == 2)
    assert(f.skillRows.M_Scarlet_KickStamp.HitLevel == 2)
    assert(f.resultRows.M_Scarlet_SwingCombo_Hit1.ResultTargetCommonMoveAlias:ToString() == "Hit_Back_050_100")
    assert(f.resultRows.M_Scarlet_SwingCombo_Hit1.ResultTargetGroggyMoveAlias:ToString() == "Hit_Back_080_300")
    assert(f.skillRows.N_TachyNPC_LightAttack01.HitLevel == 0, "N_TachyNPC stays attenuated")
    assert(f.resultRows.N_TachyNPC_SlashChain_Hit5.ResultTargetCommonMoveAlias:ToString() == "None")

    -- Handoff preserves originals across a script reload, and syncing nil restores everything.
    local saved = f.impact:handoff()
    local reloaded = Impact.new(f.env, nil, saved)
    reloaded:sync(nil, 64)
    assert(f.skillRows.N_TachyNPC_LightAttack01.HitLevel == 1)
    assert(f.resultRows.N_TachyNPC_SlashChain_Hit5.ResultTargetCommonMoveAlias:ToString() == "Hit_Back_080_300")
end

-- Partial restore drains completely before re-applying if wantedRows toggles back on mid-restore,
-- and restoreAll resolves invalidated DataTables at most once per table instead of once per edit.
do
    local f = makeFixture()
    for _ = 1, 8 do f.impact:sync({M_Scarlet = true}, 16) end
    assert(f.skillRows.M_Scarlet_SwingCombo.HitLevel == 0)
    assert(f.skillRows.M_Scarlet_KickStamp.HitLevel == 0)

    -- Step only 2 restore edits, then immediately re-request M_Scarlet:
    f.impact:sync(nil, 2)
    assert(f.impact:hasIncompleteWork() == true)
    f.impact:sync({M_Scarlet = true}, 64)
    for _ = 1, 8 do f.impact:sync({M_Scarlet = true}, 16) end
    assert(f.skillRows.M_Scarlet_SwingCombo.HitLevel == 0)
    assert(f.skillRows.M_Scarlet_KickStamp.HitLevel == 0)
    assert(f.resultRows.M_Scarlet_SwingCombo_Hit1.ResultTargetCommonMoveAlias:ToString() == "None")
    assert(f.resultRows.M_Scarlet_KickStamp_Hit1.ResultTargetCommonMoveAlias:ToString() == "None")

    local lookups = 0
    local freshSkill = makeTable(f.skillRows)
    local freshResult = makeTable(f.resultRows)
    f.skillTable.live = false
    f.resultTable.live = false
    f.env.StaticFindObject = function(path)
        lookups = lookups + 1
        if path:find("SkillTable.", 1, true) then return freshSkill end
        if path:find("SkillResultTable.", 1, true) then return freshResult end
        return nil
    end
    assert(f.impact:restoreAll() == true)
    assert(lookups == 2, "restoreAll must resolve invalidated tables once per table, got " .. tostring(lookups))
    assert(f.skillRows.M_Scarlet_SwingCombo.HitLevel == 2)
    assert(f.resultRows.M_Scarlet_KickStamp_Hit1.ResultTargetCommonMoveAlias:ToString() == "Hit_Back_080_300")
end

-- Invalidated UDataTable objects never throw during sync or restoreAll.
do
    local f = makeFixture()
    for _ = 1, 6 do f.impact:sync({M_Scarlet = true}, 16) end
    assert(f.skillRows.M_Scarlet_SwingCombo.HitLevel == 0)
    f.skillTable.live = false
    f.resultTable.live = false
    f.impact:restoreAll()
    f.impact:resetWorld()
end

print("sc_impact passed")
