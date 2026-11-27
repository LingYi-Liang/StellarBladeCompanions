package.path = "runtime/Scripts/?.lua;" .. package.path

local kit = require("sc_kit")
local json = require("sc_json")
local root = assert(os.getenv("SC_TEST_TMP"))

local function fname(text)
    return {type = function() return "FName" end, ToString = function() return text end}
end

local function tarray(items)
    local array = {type = function() return "TArray" end, GetArrayNum = function() return #items end}
    return setmetatable(array, {
        __index = function(_, i)
            if type(i) == "number" then assert(i >= 1 and i <= #items); return items[i] end
        end,
        __newindex = function() error("Unexpected array mutation") end,
    })
end

local function dataRow(fields)
    return setmetatable({}, {
        __index = fields,
        __newindex = function() error("Unexpected data row mutation") end,
    })
end

local function stance(id)
    local fields = {
        ID = id, Priority = 2, WalkSpeed = 150, RunSpeed = 225.25, JoggingRunSpeed = 300,
        LockOnRunSpeed = 185, LockOnWalkSpeed = 125, RotateAnglePerSecond = 170,
        OverrideCustomMovementMaxSpeed = 0, Condition_ActorStat = 3, Condition_ActorStatCheck = 1,
        Condition_ActorStatCheckValue = 75, Condition_BattleMode = 1, Condition_Jumping = 0,
        Condition_Swimming = 0, Condition_EventMoving = 0, Condition_ChildGuideAction = 0,
        Condition_PressCommandKey1 = 1, Condition_PressCommandKey2 = 0, Condition_MetaAI_TiredState = 0,
        bActiveCheck_PressCommandKey1 = true, bActiveCheck_PressCommandKey2 = false,
        Condition_WeaponEquipmentAlias = fname("Sword"), Condition_SecondaryWeaponEquipmentAlias = fname("None"),
        Condition_ThirdlyWeaponEquipmentAlias = fname("None"), Condition_FourthlyWeaponEquipmentAlias = fname("None"),
        Condition_DestroyCollisionGroupArray = tarray({}),
        Condition_ActiveEffectAliasArray = tarray({fname("Awake"), fname("Guard")}),
        Condition_NoneEffectAliasArray = tarray({fname("Stunned")}),
    }
    for i = 1, 5 do fields["Condition_DeactiveActorState" .. i] = i end
    for _, state in ipairs({"Peaceful", "Battle", "Groggy", "Down", "Dead", "Airborne"}) do
        for _, body in ipairs({"UpperBody", "LowerBody"}) do
            fields["AnimSet_" .. state .. "_" .. body] = fname(state .. body)
        end
    end
    return dataRow(fields)
end

local function run(failing)
    local stepIndex, step, done, result = 0
    local touches, writes, reads = {}, {}, {}
    local token = (failing and "a" or "b"):rep(32)
    local filename = "acceptance-" .. token .. ".jsonl"
    local output = root .. "/" .. filename
    local tables = {}
    local function register(tableName, rowNames, rows, openError)
        tables["/Game/Local/Data/" .. tableName .. "." .. tableName] = {
            IsValid = function() return true end,
            GetRowNames = function()
                assert(rowNames, "Character export should use its requested names")
                if openError then error(openError) end
                return rowNames
            end,
            FindRow = function(_, name)
                assert(stepIndex > 0, "Row read outside a frame")
                touches[stepIndex] = (touches[stepIndex] or 0) + 1
                reads[tableName .. "." .. name] = true
                return rows[name]
            end,
        }
    end

    local effectRows, effectNames = {}, {}
    for i = 1, 27 do
        local name = "Effect" .. i
        effectNames[i] = fname(name)
        if not failing or i ~= 13 then
            local tags = {}
            if i == 1 then for j = 1, 10 do tags[j] = fname("Tag" .. j) end end
            effectRows[name] = dataRow({ID = 2000000 + i, Flag = fname("Flag" .. i), Tags = tarray(tags),
                OverrideTribe = fname(i == 1 and "Drone" or "None"), EffectAttributeType = 2})
        end
    end
    register("EffectTable", effectNames, effectRows)

    local stanceNames = {"N_TachyNPC_Default", "m_rAVEN_BATTLE", "M_SCARLET_Idle", "NPC_Unrelated"}
    local stanceRows = {}
    for i, name in ipairs(stanceNames) do stanceRows[name] = stance(i) end
    register("CharacterStanceTable", stanceNames, stanceRows, failing and "stance name list failed")

    local characterNames = {"N_TachyNPC", "M_Tachy", "M_Raven", "M_RavenBeast", "M_Scarlet", "N_Scarlet", "N_Scarlett",
        "N_Drone", "M_DummyA", "M_ClriketA"}
    local characterRows = {}
    for i, name in ipairs(characterNames) do
        if not failing or name ~= "M_Tachy" then
            characterRows[name] = dataRow({ID = i, ActorType = 4, Rank = fname("Boss"), Tribe = fname("Monster")})
        end
    end
    register("CharacterTable", nil, characterRows)

    local tribe = {ID = 1, FileSuffix = fname("None")}
    for i = 1, 10 do
        tribe["TargetTribe" .. i] = fname(i == 10 and "Drone" or "None")
        tribe["TargetRelation" .. i] = i == 10 and 1 or 0
    end
    register("CharacterTribeTable", {"PC"}, {PC = dataRow(tribe)})

    local savedFind = _G.StaticFindObject
    _G.StaticFindObject = function(path) return tables[path] end
    local env = setmetatable({
        args = {path = "C:\\example\\" .. filename}, kit = kit,
        sc = {runtime = "offline/Runtime", perf = {snapshot = function() return {frames = 12} end}},
        keep = function(timeout) assert(timeout > 0 and timeout <= 120000) end,
        frame = function(callback) assert(not step); step = callback end,
        value = function(value) assert(not result); result = value end,
        done = function() assert(result); done = true end,
        io = {open = function(path, mode)
            assert(path == "offline/Runtime/dev/lab/" .. filename)
            assert(mode == (stepIndex == 0 and "wb" or "ab"))
            writes[stepIndex] = (writes[stepIndex] or 0) + 1
            return io.open(output, mode)
        end},
    }, {__index = _G})
    assert(loadfile("tools/acceptance/export.lua", "t", env))()
    assert(step and not result and writes[0] == 1)
    for i = 1, 30 do
        stepIndex = i
        if step() == true then assert(done); break end
    end
    _G.StaticFindObject = savedFind
    assert(done and #result.tables == 4 and result.complete == not failing and result.perf.frames == 12)
    local maxReads = 0
    for i = 1, stepIndex do
        local read = touches[i] or 0
        maxReads = math.max(maxReads, read)
        assert(read <= 12 and (writes[i] or 0) <= 1)
    end
    assert(maxReads == 12 and reads["EffectTable.Effect27"] and reads["CharacterTribeTable.PC"])
    assert(not reads["CharacterStanceTable.NPC_Unrelated"])

    local records, errors = {}, 0
    for line in io.lines(output) do
        local payload, errorMessage = json.decode(line)
        assert(payload, errorMessage)
        local key = payload.kind .. "." .. (payload.name or "")
        assert(not records[key], "Duplicate JSONL record: " .. key)
        records[key] = payload
        if payload.error then errors = errors + 1 end
    end
    assert(records["metadata."].format == 1)
    assert(errors == (failing and 2 or 0))
    local effect = records["effect.Effect1"]
    assert(effect.ID == 2000001 and effect.Flag == "Flag1" and effect.OverrideTribe == "Drone")
    assert(effect.EffectAttributeType == 2 and #effect.Tags == 10 and effect.Tags[10] == "Tag10")
    assert(json.encode(records["effect.Effect2"].Tags) == "[]")
    local pc = records["tribe.PC"]
    assert(pc.ID == 1 and pc.FileSuffix == "None")
    assert(pc.TargetTribe1 == "None" and pc.TargetRelation1 == 0 and pc.TargetTribe10 == "Drone" and pc.TargetRelation10 == 1)
    assert(result.tables[4].rows == 1 and result.tables[4].errors == 0)
    local raven = records["character.M_Raven"]
    assert(raven.ID == 3 and raven.ActorType == 4 and raven.Rank == "Boss" and raven.Tribe == "Monster")
    if failing then
        assert(result.rows == 36 and result.tables[1].rows == 26 and result.tables[1].errors == 1)
        assert(result.tables[2].rows == 0 and result.tables[2].errors == 1)
        assert(result.tables[2].firstError:find("stance name list failed", 1, true))
        assert(result.tables[3].rows == 9 and result.tables[3].errors == 1)
        assert(records["effect.Effect13"].error:find("row missing", 1, true))
        assert(records["character.M_Tachy"].error:find("row missing", 1, true))
    else
        assert(result.rows == 41 and result.tables[1].rows == 27 and result.tables[2].rows == 3 and result.tables[3].rows == 10)
        assert(records["stance.N_TachyNPC_Default"] and records["stance.M_SCARLET_Idle"] and not records["stance.NPC_Unrelated"])
        local sample = records["stance.m_rAVEN_BATTLE"]
        assert(sample.RunSpeed == 225.25 and sample.JoggingRunSpeed == 300 and sample.AnimSet_Battle_LowerBody == "BattleLowerBody")
        assert(sample.Condition_BattleMode == 1 and sample.Condition_DeactiveActorState5 == 5)
        assert(sample.bActiveCheck_PressCommandKey1 == true and sample.bActiveCheck_PressCommandKey2 == false)
        assert(table.concat(sample.Condition_ActiveEffectAliasArray, ",") == "Awake,Guard")
        assert(sample.Condition_NoneEffectAliasArray[1] == "Stunned")
        assert(json.encode(sample.Condition_DestroyCollisionGroupArray) == "[]")
    end
end

run(false)
run(true)
print("acceptance export ok")
