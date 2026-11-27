-- Development lab payload. Read table rows in bounded batches and append JSONL.
local json = require("sc_json")
local override = require("sc_table_override")
local batchSize = 12
local basename = assert(args.path:match("([^/\\]+)$"), "Missing export filename")
local token = basename:match("^acceptance%-([a-f0-9]+)%.jsonl$")
assert(token and #token == 32, "Invalid export filename")
local path = assert(sc.runtime, "Lab runtime path unavailable") .. "/dev/lab/" .. basename

local function names(values)
    local result = assert(kit.arr(values), "Name array unreadable")
    for i, item in ipairs(result) do result[i] = override.name(item) end
    return result
end

local function fields(row, selected, convert, result)
    for _, name in ipairs(selected) do result[name] = convert(row[name]) end
end

local function effect(row, result)
    fields(row, {"ID", "EffectAttributeType"}, override.number, result)
    fields(row, {"Flag", "OverrideTribe"}, override.name, result)
    result.Tags = names(row.Tags)
end

local function stance(row, result)
    fields(row, {
        "ID", "Priority", "WalkSpeed", "RunSpeed", "JoggingRunSpeed", "LockOnRunSpeed", "LockOnWalkSpeed",
        "RotateAnglePerSecond", "OverrideCustomMovementMaxSpeed",
        "Condition_ActorStat", "Condition_ActorStatCheck", "Condition_ActorStatCheckValue",
        "Condition_DeactiveActorState1", "Condition_DeactiveActorState2", "Condition_DeactiveActorState3",
        "Condition_DeactiveActorState4", "Condition_DeactiveActorState5", "Condition_BattleMode",
        "Condition_Jumping", "Condition_Swimming", "Condition_EventMoving", "Condition_ChildGuideAction",
        "Condition_PressCommandKey1", "Condition_PressCommandKey2", "Condition_MetaAI_TiredState",
    }, override.number, result)
    fields(row, {
        "AnimSet_Peaceful_UpperBody", "AnimSet_Peaceful_LowerBody", "AnimSet_Battle_UpperBody",
        "AnimSet_Battle_LowerBody", "AnimSet_Groggy_UpperBody", "AnimSet_Groggy_LowerBody",
        "AnimSet_Down_UpperBody", "AnimSet_Down_LowerBody", "AnimSet_Dead_UpperBody", "AnimSet_Dead_LowerBody",
        "AnimSet_Airborne_UpperBody", "AnimSet_Airborne_LowerBody", "Condition_WeaponEquipmentAlias",
        "Condition_SecondaryWeaponEquipmentAlias", "Condition_ThirdlyWeaponEquipmentAlias",
        "Condition_FourthlyWeaponEquipmentAlias",
    }, override.name, result)
    fields(row, {"Condition_DestroyCollisionGroupArray", "Condition_ActiveEffectAliasArray",
        "Condition_NoneEffectAliasArray"}, names, result)
    for _, name in ipairs({"bActiveCheck_PressCommandKey1", "bActiveCheck_PressCommandKey2"}) do
        local flag = row[name]
        assert(type(flag) == "boolean", name .. " unreadable")
        result[name] = flag
    end
end

local function character(row, result)
    fields(row, {"ID", "ActorType"}, override.number, result)
    fields(row, {"Rank", "Tribe"}, override.name, result)
end

local function tribe(row, result)
    result.ID = override.number(row.ID)
    result.FileSuffix = override.name(row.FileSuffix)
    for i = 1, 10 do
        result["TargetTribe" .. i] = override.name(row["TargetTribe" .. i])
        result["TargetRelation" .. i] = override.number(row["TargetRelation" .. i])
    end
end

local function companionStance(name)
    return name:find("tachy", 1, true) or name:find("raven", 1, true) or name:find("scarlet", 1, true)
end

local tables = {
    {kind = "effect", name = "EffectTable", read = effect},
    {kind = "stance", name = "CharacterStanceTable", read = stance, select = companionStance},
    {kind = "character", name = "CharacterTable", read = character,
        requested = {"N_TachyNPC", "M_Tachy", "M_Raven", "M_RavenBeast", "M_Scarlet", "N_Scarlet", "N_Scarlett",
            "N_Drone", "M_DummyA", "M_ClriketA"}},
    {kind = "tribe", name = "CharacterTribeTable", read = tribe},
}

local function append(lines, mode)
    local file = assert(io.open(path, mode))
    local ok, reason = file:write(table.concat(lines, "\n"), "\n")
    local closed, closeReason = file:close()
    assert(ok, reason)
    assert(closed, closeReason)
end

local summaries = json.array()
local index, cursor, count = 1, 1, 0
local data, rowNames
local function open(spec)
    local object = assert(kit.find(spec.path), "Data table is not loaded: " .. spec.path)
    local listed = spec.requested or object:GetRowNames()
    assert(type(listed) == "table" and #listed > 0, "No row names returned: " .. spec.path)
    return object, listed
end

append({json.encode({kind = "metadata", format = 1})}, "wb")
keep(118000)
frame(function()
    local spec = tables[index]
    if not spec then
        local complete = true
        for _, summary in ipairs(summaries) do
            if summary.errors > 0 or summary.rows == 0 then complete = false end
        end
        value({tables = summaries, rows = count, complete = complete, perf = sc.perf:snapshot()})
        done()
        return true
    end
    if not rowNames then
        spec.path = "/Game/Local/Data/" .. spec.name .. "." .. spec.name
        summaries[index] = {kind = spec.kind, path = spec.path, rows = 0, errors = 0}
        local ok, opened, listed = pcall(open, spec)
        if ok then
            data, rowNames = opened, listed
        else
            summaries[index].errors, summaries[index].firstError = 1, tostring(opened)
            index = index + 1
        end
        return
    end
    local lines, summary = {}, summaries[index]
    local batchRows = 0
    for i = cursor, math.min(#rowNames, cursor + batchSize - 1) do
        local record = {kind = spec.kind}
        local ok, reason = pcall(function()
            record.name = override.name(rowNames[i])
            if spec.select and not spec.select(record.name:lower()) then return end
            spec.read(override.row(data, record.name), record)
            lines[#lines + 1] = json.encode(record)
            batchRows = batchRows + 1
        end)
        if not ok then
            summary.errors = summary.errors + 1
            summary.firstError = summary.firstError or tostring(reason)
            lines[#lines + 1] = json.encode({kind = spec.kind, name = record.name, error = tostring(reason)})
        end
    end
    if #lines > 0 then append(lines, "ab") end
    summary.rows = summary.rows + batchRows
    count = count + batchRows
    cursor = cursor + batchSize
    if cursor > #rowNames then
        index, cursor, data, rowNames = index + 1, 1, nil, nil
    end
end)
