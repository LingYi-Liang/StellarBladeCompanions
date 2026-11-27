-- Game-thread data table edits. Snapshot scalar fields before writing, verify
-- each edit on a fresh row, and retain the snapshot until restore succeeds.
local Override = {}

function Override.data(env, path, previous)
    local data = previous
    if not data or not data:IsValid() then data = env.StaticFindObject(path) end
    assert(data and data:IsValid(), path .. " unavailable")
    return data
end

function Override.row(data, key, expectedId)
    assert(data:IsValid(), "Data table became unavailable")
    local row = assert(data:FindRow(key), "Data table row missing: " .. key)
    if type(row.IsValid) == "function" then assert(row:IsValid(), "Invalid data table row: " .. key) end
    if expectedId ~= nil then assert(row.ID == expectedId, "Data table row ID mismatch: " .. key) end
    return row
end

function Override.name(value)
    if type(value) ~= "string" and value ~= nil then value = value:ToString() end
    assert(type(value) == "string" and value ~= "", "Unreadable FName")
    return value
end

function Override.number(value)
    assert(type(value) == "number" and value > -math.huge and value < math.huge, "Unreadable numeric field")
    return value
end

local function read(row, field)
    local value = row[field[1]]
    if field[2] == "name" then return Override.name(value) end
    return Override.number(value)
end

local function write(env, row, field, value)
    if field[2] == "name" then value = env.FName(value) end
    row[field[1]] = value
end

function Override.snapshot(path, data, key, fields, expectedId)
    local row = Override.row(data, key, expectedId)
    local original = {}
    for _, field in ipairs(fields) do original[field[1]] = read(row, field) end
    return {path = path, data = data, key = key, id = Override.number(row.ID), fields = fields, original = original}
end

local function verify(edit, values, applying)
    local row = Override.row(edit.data, edit.key, edit.id)
    for _, field in ipairs(edit.fields) do
        local name = field[1]
        local expected = values[name]
        if expected == nil then expected = edit.original[name] end
        if expected ~= nil then
            local actual = read(row, field)
            if actual ~= expected then
                -- Only new stat values may be rounded by native float storage.
                local rounded = applying and values[name] ~= nil and field[2] == "stat"
                    and actual == string.unpack("f", string.pack("f", expected))
                assert(rounded, edit.key .. "." .. name .. " readback mismatch")
            end
        end
    end
end

function Override.apply(env, edit, values)
    local row = Override.row(edit.data, edit.key, edit.id)
    for _, field in ipairs(edit.fields) do
        local value = values[field[1]]
        if value ~= nil and read(row, field) ~= value then write(env, row, field, value) end
    end
    verify(edit, values, true)
end

function Override.restore(env, edit)
    local ok, reason = pcall(function()
        edit.data = Override.data(env, edit.path, edit.data)
        local row = Override.row(edit.data, edit.key, edit.id)
        local errors = {}
        for _, field in ipairs(edit.fields) do
            local value = edit.original[field[1]]
            if value ~= nil then
                local readable, current = pcall(read, row, field)
                if not readable or current ~= value then
                    local written, writeError = pcall(write, env, row, field, value)
                    if not written then errors[#errors + 1] = tostring(writeError) end
                end
            end
        end
        local verified, readError = pcall(verify, edit, edit.original)
        if not verified then
            errors[#errors + 1] = tostring(readError)
            error(table.concat(errors, " | "), 0)
        end
    end)
    if not ok then return nil, reason end
    return true
end

return Override
