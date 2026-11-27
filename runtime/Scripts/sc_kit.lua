-- Read-only reflection for lab jobs. Call on the game thread.
-- valid(o), addr(o), name(o), full(o), find(path) return checked identities.
-- chain(o) returns names from derived class to base.
-- props(o, pattern?) returns {name, type, value} rows along the class chain.
-- funcs(o, pattern?) returns {name, params, returns, parametersExact} rows.
-- Parameter rows carry name and type. Whether a return exists is inferred
-- from the ReturnValue convention on loaders without property flag reflection.
-- str(v, depth?) formats values. arr(v) copies TArray values into a Lua array
-- with json.null for nil entries, or returns nil when the array cannot be read.
local json = require("sc_json")
local Kit = {}
local PREVIEW_ITEMS = 8

local function get(object, key)
    return object[key]
end

local function call(object, method, ...)
    local ok, fn = pcall(get, object, method)
    if not ok or type(fn) ~= "function" then return nil end
    local called, value = pcall(fn, object, ...)
    if called then return value, true end
end

local function kind(value)
    local luaType = type(value)
    if luaType ~= "table" and luaType ~= "userdata" then return luaType end
    local unrealType = call(value, "type")
    return type(unrealType) == "string" and unrealType or luaType
end

local function unwrap(value)
    local wrapper = kind(value)
    if wrapper == "RemoteUnrealParam" or wrapper == "LocalUnrealParam" then
        return (call(value, "get"))
    end
    return value
end

local function valid(object)
    return call(object, "IsValid") == true
end

local function objectCall(object, method, ...)
    if valid(object) then return call(object, method, ...) end
end

local function nameOf(object)
    local fname = objectCall(object, "GetFName")
    return type(fname) == "string" and fname or call(fname, "ToString")
end

function Kit.valid(object)
    return valid(unwrap(object))
end

function Kit.addr(object)
    object = unwrap(object)
    if kind(object) == "UScriptStruct" then return (objectCall(object, "GetStructAddress")) end
    return (objectCall(object, "GetAddress"))
end

function Kit.name(object)
    return nameOf(unwrap(object))
end

function Kit.full(object)
    return (objectCall(unwrap(object), "GetFullName"))
end

function Kit.find(path)
    if type(path) ~= "string" or type(StaticFindObject) ~= "function" then return nil end
    local ok, object = pcall(StaticFindObject, path)
    if ok and valid(object) then return object end
end

local function classOf(object)
    if not valid(object) then return nil end
    local unrealType = kind(object)
    if unrealType == "UClass" or unrealType == "UStruct" or unrealType == "UScriptStruct"
        or call(object, "IsClass") == true then
        return object
    end
    return call(object, "GetClass")
end

local function visitClasses(class, visit)
    local seen = {}
    for _ = 1, 64 do
        if not valid(class) then return end
        local identity = Kit.addr(class) or class
        if seen[identity] then return end
        seen[identity] = true
        if visit(class) then return end
        class = objectCall(class, "GetSuperStruct")
    end
end

function Kit.chain(object)
    local names = json.array()
    visitClasses(classOf(unwrap(object)), function(class)
        names[#names + 1] = nameOf(class) or "<unnamed>"
    end)
    return names
end

local function matcher(pattern)
    if pattern == nil then return function() return true end end
    if type(pattern) ~= "string" then return function() return false end end
    -- Fold literals and letter case classes while preserving other Lua escapes.
    local folded = pattern:gsub("%%?.", function(atom)
        if atom == "%l" or atom == "%u" then return "%a" end
        if atom == "%L" or atom == "%U" then return "%A" end
        if atom:sub(1, 1) == "%" then return atom end
        return atom:lower()
    end)
    return function(name)
        local ok, index = pcall(string.find, name:lower(), folded)
        return ok and index ~= nil
    end
end

local function propertyInfo(property)
    -- FProperties are not UObjects. GetFullName returns nil for an empty wrapper.
    if call(property, "IsValid") == false then return end
    local fullName = call(property, "GetFullName")
    if type(fullName) ~= "string" then return end
    local fname = call(property, "GetFName")
    local name = type(fname) == "string" and fname or call(fname, "ToString")
    return name, fullName:match("^(%S+)%s") or "<unknown>"
end

local function fields(class, visit)
    local _, visited = objectCall(class, "ForEachProperty", function(property)
        local name, propertyType = propertyInfo(property)
        if type(name) == "string" then return visit(property, name, propertyType) end
    end)
    return visited == true
end

function Kit.props(object, pattern)
    object = unwrap(object)
    local results = json.array()
    local matches = matcher(pattern)
    local seen = {}
    local isStruct = kind(object) == "UScriptStruct"
    visitClasses(classOf(object), function(class)
        fields(class, function(_, name, propertyType)
            if seen[name] or not matches(name) then return end
            seen[name] = true
            local ok, value
            if valid(object) and (not isStruct or call(object, "IsMappedToObject") ~= false) then
                ok, value = pcall(get, object, name)
            end
            results[#results + 1] = {name = name, type = propertyType,
                value = ok and Kit.str(value) or "<unavailable>"}
        end)
    end)
    return results
end

local function functionSignature(method, name)
    local row = {name = name, params = json.array(), parametersExact = true}
    local visited = fields(method, function(property, field, propertyType)
        local parameter = {name = field, type = propertyType}
        local flags = call(property, "GetPropertyFlags")
        flags = type(flags) == "number" and math.tointeger(flags) or nil
        if flags then
            if (flags & 0x400) ~= 0 then -- CPF_ReturnParm
                row.returns = parameter
            elseif (flags & 0x80) ~= 0 then -- CPF_Parm
                row.params[#row.params + 1] = parameter
            end
        else
            row.parametersExact = false
            if field:lower() == "returnvalue" then
                row.returns = parameter
            else
                row.params[#row.params + 1] = parameter
            end
        end
    end)
    if not visited then row.parametersExact = false end
    return row
end

function Kit.funcs(classOrObject, pattern)
    local results = json.array()
    local matches = matcher(pattern)
    local seen = {}
    visitClasses(classOf(unwrap(classOrObject)), function(class)
        objectCall(class, "ForEachFunction", function(method)
            local name = nameOf(method)
            if type(name) ~= "string" or seen[name] or not matches(name) then return end
            seen[name] = true
            results[#results + 1] = functionSignature(method, name)
        end)
    end)
    return results
end

local function length(value)
    return #value
end

local function indexArray(value, count, limit)
    local results = json.array()
    for i = 1, math.min(count, limit or count) do
        local ok, element = pcall(get, value, i)
        if not ok then return nil end
        element = unwrap(element)
        if element == nil then element = json.null end
        results[i] = element
    end
    return results
end

local function arrayValues(value, limit)
    local unrealType = kind(value)
    if unrealType == "table" then return indexArray(value, rawlen(value), limit), rawlen(value) end
    if unrealType ~= "TArray" or call(value, "IsValid") == false then return nil end

    local count = call(value, "GetArrayNum")
    local meta = getmetatable(value)
    if count == nil and (type(value) == "userdata" or type(meta) == "table" and rawget(meta, "__len")) then
        local ok, size = pcall(length, value)
        if ok then count = size end
    end
    count = type(count) == "number" and math.tointeger(count) or nil
    if count and count < 0 then count = nil end

    -- Some wrappers grow on out-of-range reads. Use only a known length.
    if count then
        local indexed = indexArray(value, count, limit)
        if indexed then return indexed, count end
    end
    local results = json.array()
    local observed = 0
    local ok = pcall(function()
        value:ForEach(function(_, element)
            observed = observed + 1
            if not limit or observed <= limit then
                element = unwrap(element)
                if element == nil then element = json.null end
                results[observed] = element
            end
            return limit ~= nil and count ~= nil and observed >= limit
        end)
    end)
    if ok then return results, count or observed end
end

function Kit.arr(value)
    return (arrayValues(unwrap(value)))
end

local function safeString(value)
    local ok, text = pcall(tostring, value)
    return ok and text or "<unprintable>"
end

local function format(value, depth)
    value = unwrap(value)
    if value == json.null then return "nil" end
    local unrealType = kind(value)
    if unrealType == "FName" or unrealType == "FString" or unrealType == "FText" then
        return call(value, "ToString") or "<unavailable " .. unrealType .. ">"
    end
    if unrealType == "TArray" then
        local sample, count = arrayValues(value, depth > 0 and PREVIEW_ITEMS or 0)
        if not sample then return "<unavailable TArray>" end
        local header = "TArray[" .. count .. "]"
        if depth <= 0 or count == 0 then return header end
        local parts = {}
        for i, element in ipairs(sample) do parts[i] = format(element, depth - 1) end
        if count > #sample then parts[#parts + 1] = "..." end
        return header .. " {" .. table.concat(parts, ", ") .. "}"
    end
    if unrealType == "UScriptStruct" and valid(value) then
        local name = nameOf(value) or unrealType
        if depth <= 0 or call(value, "IsMappedToObject") == false then return name end
        local parts = {}
        fields(value, function(_, field)
            local ok, child = pcall(get, value, field)
            parts[#parts + 1] = field .. "=" .. (ok and format(child, depth - 1) or "<unavailable>")
            return #parts >= PREVIEW_ITEMS
        end)
        return name .. " {" .. table.concat(parts, ", ") .. "}"
    end
    if type(value) == "table" or type(value) == "userdata" then
        local live = call(value, "IsValid")
        if live == false then return "<invalid " .. unrealType .. ">" end
        if live == true then return call(value, "GetFullName") or "<" .. unrealType .. ">" end
    end
    if unrealType == "table" and depth > 0 then
        local keys = {}
        for key in next, value do keys[#keys + 1] = {key = key, label = safeString(key)} end
        table.sort(keys, function(a, b) return a.label < b.label end)
        local parts = {}
        for i = 1, math.min(#keys, PREVIEW_ITEMS) do
            local entry = keys[i]
            parts[i] = entry.label .. "=" .. format(rawget(value, entry.key), depth - 1)
        end
        if #keys > PREVIEW_ITEMS then parts[#parts + 1] = "..." end
        return "{" .. table.concat(parts, ", ") .. "}"
    end
    return safeString(value)
end

function Kit.str(value, depth)
    depth = type(depth) == "number" and math.tointeger(depth) or 1
    return format(value, math.min(4, math.max(0, depth)))
end

return Kit
