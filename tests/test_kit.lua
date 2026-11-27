package.path = "runtime/Scripts/?.lua;" .. package.path

local kit = require("sc_kit")
local json = require("sc_json")

local function wrapper(kind, value)
    return {type = function() return kind end, get = function() return value end}
end

local function text(kind, value)
    return {type = function() return kind end, ToString = function() return value end}
end

local function property(name, kind, flags)
    return {
        GetFullName = function() return kind .. " /Script/SB.Fixture:" .. name end,
        GetFName = function() return text("FName", name) end,
        GetPropertyFlags = flags and function() return flags end,
    }
end

local function visit(values, callback)
    for _, value in ipairs(values) do
        if callback(value) then break end
    end
end

local function object(kind, name, address, fields, methods, superclass)
    return {
        type = function() return kind end,
        IsValid = function() return true end,
        GetAddress = function() return address end,
        GetFName = function() return text("FName", name) end,
        GetFullName = function() return kind .. " /Script/SB." .. name end,
        GetSuperStruct = function() return superclass end,
        ForEachProperty = function(_, callback) visit(fields or {}, callback) end,
        ForEachFunction = function(_, callback) visit(methods or {}, callback) end,
    }
end

local invalidAccess = 0
local invalid = {
    type = function() return "UObject" end,
    IsValid = function() return false end,
    GetAddress = function() invalidAccess = invalidAccess + 1 end,
    GetFName = function() invalidAccess = invalidAccess + 1 end,
    GetFullName = function() invalidAccess = invalidAccess + 1 end,
    GetClass = function() invalidAccess = invalidAccess + 1 end,
    ForEachProperty = function() invalidAccess = invalidAccess + 1 end,
}
local nullProperty = {
    GetFullName = function() return nil end,
    GetFName = function() invalidAccess = invalidAccess + 1 end,
}
local move = object("UFunction", "Move", 0x401, {
    property("Target", "ObjectProperty", 0x80),
    property("LocalTemp", "FloatProperty", 0),
    property("Succeeded", "BoolProperty", 0x480),
})
local check = object("UFunction", "CanMove", 0x402, {
    property("Speed", "FloatProperty"),
    property("ReturnValue", "BoolProperty"),
})
local base = object("UStruct", "Base", 0x202, {
    property("Enabled", "BoolProperty"), property("Health", "IntProperty"),
}, {check}, invalid)
local child = object("UClass", "Derived", 0x201, {
    property("Target", "ObjectProperty"), property("Health", "IntProperty"), nullProperty,
}, {move, invalid}, base)
local actor = object("UObject", "Actor", 0x123)
actor.GetClass = function() return child end
actor.Target, actor.Health, actor.Enabled = invalid, 42, false
local remote = wrapper("RemoteUnrealParam", actor)

assert(kit.valid(actor) and kit.valid(remote) and not kit.valid(nil) and not kit.valid(invalid))
assert(kit.addr(remote) == 0x123 and select("#", kit.addr(actor)) == 1)
assert(kit.name(remote) == "Actor" and kit.full(remote) == "UObject /Script/SB.Actor")
assert(select("#", kit.full(actor)) == 1 and kit.full(invalid) == nil)
assert(kit.addr(invalid) == nil and kit.name(invalid) == nil and #kit.chain(invalid) == 0)
assert(kit.str(invalid) == "<invalid UObject>" and invalidAccess == 0)

do
    _G.StaticFindObject = function(path)
        if path == "/Script/SB.Actor" then return actor end
        if path == "/Script/SB.Invalid" then return invalid end
        error("lookup failed")
    end
    assert(kit.find("/Script/SB.Actor") == actor)
    assert(kit.find("/Script/SB.Invalid") == nil and kit.find("missing") == nil and kit.find(false) == nil)
    _G.StaticFindObject = nil
    assert(kit.find("/Script/SB.Actor") == nil)
end

do
    assert(table.concat(kit.chain(actor), ">") == "Derived>Base")
    assert(table.concat(kit.chain(child), ">") == "Derived>Base")
    local props = kit.props(actor)
    assert(#props == 3)
    assert(props[1].name == "Target" and props[1].type == "ObjectProperty")
    assert(props[1].value == "<invalid UObject>")
    assert(props[2].name == "Health" and props[2].value == "42")
    assert(props[3].name == "Enabled" and props[3].value == "false")
    assert(#kit.props(actor, "^[Hh][E-Z]%a+$") == 1)
    assert(#kit.props(actor, "[") == 0 and #kit.props(actor, {}) == 0)
    assert(invalidAccess == 0)

    local methods = kit.funcs(actor, "MoVE$")
    assert(#methods == 2)
    assert(methods[1].name == "Move" and methods[1].parametersExact)
    assert(#methods[1].params == 1 and methods[1].params[1].name == "Target")
    assert(methods[1].params[1].type == "ObjectProperty" and methods[1].returns.name == "Succeeded")
    assert(methods[2].name == "CanMove" and not methods[2].parametersExact)
    assert(#methods[2].params == 1 and methods[2].params[1].type == "FloatProperty")
    assert(methods[2].returns.type == "BoolProperty")
    assert(#kit.funcs(child, "^move$") == 1 and #kit.funcs(invalid) == 0 and invalidAccess == 0)

    base.GetSuperStruct = function() return child end
    assert(#kit.chain(actor) == 2)
    base.GetSuperStruct = function() return invalid end
end

do
    local items = {10, false, "three", 4, 5, 6, 7, 8, 9}
    local reads = 0
    local indexed = setmetatable({
        type = function() return "TArray" end,
        GetArrayNum = function() return #items end,
    }, {__index = function(_, index)
        if type(index) ~= "number" then return nil end
        assert(index >= 1 and index <= #items, "out-of-bounds TArray read")
        reads = reads + 1
        return items[index]
    end})
    local sample = kit.str(indexed)
    assert(sample == "TArray[9] {10, false, three, 4, 5, 6, 7, 8, ...}" and reads == 8)
    assert(kit.str(indexed, 0) == "TArray[9]" and reads == 8)
    local copied = kit.arr(indexed)
    assert(#copied == 9 and copied[2] == false and copied[9] == 9)

    local enumerated = setmetatable({
        type = function() return "TArray" end,
        ForEach = function(_, callback)
            callback(1, wrapper("LocalUnrealParam", 11))
            callback(2, wrapper("RemoteUnrealParam"))
            callback(3, wrapper("RemoteUnrealParam", true))
        end,
    }, {__index = function(_, key)
        if type(key) == "number" then error("indexing unavailable") end
    end})
    copied = kit.arr(enumerated)
    assert(#copied == 3 and copied[1] == 11 and copied[2] == json.null and copied[3] == true)
    assert(kit.str(enumerated) == "TArray[3] {11, nil, true}")
    enumerated.GetArrayNum = function() return 3 end
    assert(kit.str(enumerated) == "TArray[3] {11, nil, true}")
    enumerated.IsValid = function() return false end
    assert(kit.arr(enumerated) == nil and kit.str(enumerated) == "<unavailable TArray>")
    assert(kit.arr("not an array") == nil and kit.arr({5, 6})[2] == 6)
end

do
    assert(kit.str(text("FName", "Ability")) == "Ability")
    assert(kit.str(text("FString", "value")) == "value")
    assert(kit.str(text("FText", "description")) == "description")
    assert(kit.str(actor) == kit.full(actor))
    local vector = object("UScriptStruct", "Vector", 0, {
        property("X", "FloatProperty"), property("Y", "FloatProperty"),
    })
    vector.GetStructAddress = function() return 0x300 end
    vector.IsMappedToObject = function() return true end
    vector.X, vector.Y = 3, -5
    assert(kit.addr(vector) == 0x300 and kit.str(vector, 1) == "Vector {X=3, Y=-5}")
    assert(kit.str(vector, 0) == "Vector")
    vector.IsMappedToObject = function() return false end
    assert(kit.str(vector, 1) == "Vector" and kit.props(vector)[1].value == "<unavailable>")
    assert(kit.str({beta = false, alpha = 3}) == "{alpha=3, beta=false}")
    assert(kit.str(setmetatable({}, {__tostring = function() error("failed") end}), 0) == "<unprintable>")
end

print("sc_kit ok")
