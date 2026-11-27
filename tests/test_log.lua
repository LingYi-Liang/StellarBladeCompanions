package.path = "runtime/Scripts/?.lua;" .. package.path
local Log = require("sc_log")
local now, output = 0, {}
local log = Log.new{clock = function() return now end, sink = function(line) output[#output + 1] = line end}
assert(log:write("state", "a"))
assert(not log:write("state", "a"))
assert(log:write("state", "b"))
assert(log:write("state", "a"))
assert(log:write("other", "a\nb\r\n"))
assert(output[1] == "[SC] a\n" and output[4] == "[SC] a | b\n")
for _ = 1, 120 do log:write(nil, "repeat") end
assert(#output == 119)
now = 60
log:flush()
assert(#output == 120 and output[120] == "[SC] Log lines suppressed: 5\n")
assert(not log:write("state", "a") and log:write("state", "c"))
assert(#output == 121)
