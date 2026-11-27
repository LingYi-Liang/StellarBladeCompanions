-- encode(value) -> JSON; decode(text) -> value or nil, reason.
-- null preserves JSON null; array([table]) marks an array, including an empty one.
local Json = { null = {} }
local arrayType = {}

function Json.array(items)
    return setmetatable(items or {}, arrayType)
end

local escapes = {
    ['"'] = '\\"', ['\\'] = '\\\\', ['\b'] = '\\b', ['\f'] = '\\f',
    ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t',
}

local function quote(value)
    if not utf8.len(value) then
        value = value:gsub("[\128-\255]", function(byte)
            return utf8.char(byte:byte())
        end)
    end
    return '"' .. value:gsub('[%z\1-\31\\"]', function(char)
        return escapes[char] or string.format("\\u%04x", char:byte())
    end) .. '"'
end

local function write(value, seen, depth)
    local kind = type(value)
    if rawequal(value, Json.null) or kind == "nil" then return "null" end
    if kind == "boolean" then return tostring(value) end
    if kind == "number" then
        if value ~= value or math.abs(value) == math.huge then return "null" end
        local integer = math.tointeger(value)
        if integer then return tostring(integer) end
        local short = tostring(value)
        if tonumber(short) == value then return (short:gsub(",", ".")) end
        return (string.format("%.17g", value):gsub(",", "."))
    end
    if kind == "string" then return quote(value) end
    if kind ~= "table" then
        local ok, description = pcall(tostring, value)
        return quote(ok and description or ("<" .. kind .. ">"))
    end
    if seen[value] then return '"<cycle>"' end
    if depth >= 128 then return '"<depth limit>"' end
    seen[value] = true

    local count, length, dense = 0, 0, true
    local keys = {}
    for key in next, value do
        count = count + 1
        if type(key) == "number" and math.tointeger(key) and key > 0 then
            length = math.max(length, key)
        else
            dense = false
        end
        if type(key) == "string" then keys[#keys + 1] = key end
    end
    dense = dense and count == length and (count > 0 or getmetatable(value) == arrayType)
    local parts = {}
    if dense then
        for index = 1, length do
            parts[index] = write(rawget(value, index), seen, depth + 1)
        end
    else
        -- Lua numeric keys in a sparse/mixed table become JSON object names.
        local numeric = {}
        for key in next, value do
            if type(key) == "number" then
                local name = tostring(key)
                if rawget(value, name) == nil then
                    numeric[name] = key
                    keys[#keys + 1] = name
                end
            end
        end
        table.sort(keys)
        for index, name in ipairs(keys) do
            parts[index] = quote(name) .. ":" .. write(rawget(value, numeric[name] or name), seen, depth + 1)
        end
    end
    seen[value] = nil
    if dense then return "[" .. table.concat(parts, ",") .. "]" end
    return "{" .. table.concat(parts, ",") .. "}"
end

function Json.encode(value)
    local result = write(value, {}, 0)
    return result
end

local unescape = {
    ['"'] = '"', ['\\'] = '\\', ['/'] = '/', b = '\b', f = '\f', n = '\n', r = '\r', t = '\t',
}

local function parse(text)
    local position = 1
    local function fail(reason)
        error(string.format("%s at byte %d", reason, position), 0)
    end

    local function space()
        local _, last = text:find("^[ \t\r\n]*", position)
        position = last + 1
    end

    local function take(token)
        if text:sub(position, position + #token - 1) ~= token then return false end
        position = position + #token
        return true
    end

    local function hex()
        local digits = text:sub(position, position + 3)
        if not digits:match("^%x%x%x%x$") then fail("invalid Unicode escape") end
        position = position + 4
        return tonumber(digits, 16)
    end

    local function readString()
        local parts = {}
        while true do
            local special = text:find('["\\%z\1-\31]', position)
            if not special then fail("unterminated string") end
            parts[#parts + 1] = text:sub(position, special - 1)
            position = special
            if take('"') then return table.concat(parts) end
            if not take('\\') then fail("unescaped control character") end
            local escape = text:sub(position, position)
            position = position + 1
            if escape == "u" then
                local point = hex()
                if point >= 0xd800 and point <= 0xdbff then
                    if not take("\\u") then fail("missing low surrogate") end
                    local low = hex()
                    if low < 0xdc00 or low > 0xdfff then fail("invalid low surrogate") end
                    point = 0x10000 + (point - 0xd800) * 1024 + low - 0xdc00
                elseif point >= 0xdc00 and point <= 0xdfff then
                    fail("unpaired low surrogate")
                end
                parts[#parts + 1] = utf8.char(point)
            else
                if not unescape[escape] then fail("invalid escape") end
                parts[#parts + 1] = unescape[escape]
            end
        end
    end

    local function digits(pattern)
        local first, last = text:find(pattern, position)
        if not first then fail("expected digit") end
        position = last + 1
    end

    local function readNumber()
        local first = position
        take("-")
        if not take("0") then digits("^[1-9][0-9]*") end
        if take(".") then digits("^[0-9]+") end
        if take("e") or take("E") then
            if not take("+") then take("-") end
            digits("^[0-9]+")
        end
        local value = tonumber(text:sub(first, position - 1))
        if value == nil or math.abs(value) == math.huge then fail("number out of range") end
        return value
    end

    local readValue
    local function collection(depth, object)
        local result = object and {} or Json.array()
        local closing = object and "}" or "]"
        space()
        if take(closing) then return result end
        repeat
            space()
            local key = #result + 1
            if object then
                if not take('"') then fail("expected object key") end
                key = readString()
                space()
                if not take(":") then fail("expected colon") end
            end
            result[key] = readValue(depth + 1)
            space()
            if take(closing) then return result end
        until not take(",")
        fail("expected comma or " .. closing)
    end

    readValue = function(depth)
        if depth >= 128 then fail("nesting limit") end
        space()
        if take('"') then return readString() end
        if take("{") then return collection(depth, true) end
        if take("[") then return collection(depth, false) end
        if take("true") then return true end
        if take("false") then return false end
        if take("null") then return Json.null end
        if text:sub(position, position):match("[0-9%-]") then return readNumber() end
        fail("expected value")
    end

    local value = readValue(0)
    space()
    if position <= #text then fail("trailing data") end
    return value
end

function Json.decode(text)
    if type(text) ~= "string" then return nil, "expected JSON text" end
    local length, invalid = utf8.len(text)
    if not length then return nil, "invalid UTF-8 at byte " .. invalid end
    local ok, value = pcall(parse, text)
    if ok then return value end
    return nil, value
end

return Json
