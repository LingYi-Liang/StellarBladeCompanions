package.path = "runtime/Scripts/?.lua;" .. package.path
local Json = require("sc_json")

local sample = {
    z = {"伊芙", false, Json.null, 42, 0.25, Json.array()},
    a = '\0\1\31\n\r\t\b\f"\\/',
}
local encoded = Json.encode(sample)
assert(encoded == '{"a":"\\u0000\\u0001\\u001f\\n\\r\\t\\b\\f\\"\\\\/","z":["伊芙",false,null,42,0.25,[]]}', encoded)
assert(Json.encode(assert(Json.decode(encoded))) == encoded)
assert(Json.decode('  "\\u4f0a\\u8299 \\uD83D\\ude80 \\/"  ') == "伊芙 🚀 /")
assert(Json.decode(" -0.5e+2 \r\n") == -50)
assert(Json.decode(" false ") == false)
assert(Json.decode("null") == Json.null)
assert(Json.encode(nil) == "null")
assert(Json.encode(0 / 0) == "null" and Json.encode(math.huge) == "null")
assert(Json.encode({a = 2, b = 1}) == Json.encode({b = 1, a = 2}))
assert(Json.encode({[3] = true, a = false}) == '{"3":true,"a":false}')
assert(Json.encode({}) == "{}")
assert(Json.decode(Json.encode(1.2345678901234567)) == 1.2345678901234567)
assert(Json.decode(Json.encode(io.stdout)):match("file"))

local cycle = {}
cycle.self = cycle
assert(Json.encode(cycle) == '{"self":"<cycle>"}')

for _, input in ipairs({
    "", " ", "01", "-01", "+1", "1.", "1e", "1e+", "-", "[1,]", "[1 2]",
    '{"a":1,}', "{a:1}", '{"a" 1}', "{}x", '"\\q"', '"\\u12xx"', '"\\ud800"',
    '"\\udc00"', '"\\ud800\\u0041"', '"unterminated', '"raw\nline"', '"\255"',
    "1e999", "true\v", string.rep("[", 130),
}) do
    local result, reason = Json.decode(input)
    assert(result == nil and type(reason) == "string" and reason ~= "", input)
end
assert(select(2, Json.decode(1)) == "expected JSON text")
