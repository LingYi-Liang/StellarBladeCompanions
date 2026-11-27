package.path = "runtime/Scripts/?.lua;" .. package.path
local Perf = require("sc_perf")
local Log = require("sc_log")

local now, lines = 0, {}
local clock = function() return now end
local log = Log.new{clock = clock, sink = function(line) lines[#lines + 1] = line end}
local perf = Perf.new{log = log, clock = clock}
assert(perf:snapshot().last10s.frameGap.count == 0)
for index = 1, 20 do
    now = index
    perf:pump(index, now, {world = 0.1, bridge = index / 2, lab = 0.25,
        a = 0.05, b = 0.05, c = 0.05, d = 0.05})
end
perf:frameCost(0.31, now)
perf:frameCost(0.3, now)
perf:frameCost(0.299, now)
perf:frameGap(50, now)
perf:frameGap(12, now)
local summary = perf:snapshot()
local minute = summary.last60s.pump
assert(minute.count == 20 and minute.avg == 10.5 and minute.max == 20)
assert(minute.slow == 17 and minute.p95 == 19 and minute.p95Samples == 20)
assert(summary.last10s.pump.count == 11 and summary.last10s.pump.avg == 15)
assert(summary.last10s.frameCost.slow == 2 and summary.last10s.frameGap.slow == 1)
local stages = minute.stages
assert(#stages == 6 and stages[1].name == "bridge" and stages[1].share == 0.5)
assert(stages[2].name == "lab" and stages[3].name == "world" and stages[6].name == "c")
assert(#lines == 17)

for _ = 1, 70 do perf:pump(4, now) end
assert(#lines == 60)
perf:report()
assert(#lines == 60)
now = 60
for _ = 1, 3 do perf:report() end
assert(#lines == 61 and lines[61]:match("Perf 60s.*frameGap"))
now = 81
assert(perf:snapshot().last60s.pump.count == 0)

now = 0
local busy = Perf.new{clock = clock}
for index = 1, 3000 do
    now = index / 60
    busy:frameCost(index / 100, now)
end
local many = busy:snapshot().last60s.frameCost
assert(many.count == 3000 and many.p95Samples == 3000)
assert(many.p95 == 28.5 and many.max == 30)

-- summary(index) yields one series at a time and matches snapshot().
now = 0
local split = Perf.new{clock = clock}
for index = 1, 100 do
    now = index / 60
    split:frameGap(index <= 95 and 16 or 33, now)
    split:frameCost(index <= 90 and 0 or 1, now)
    split:pump(index % 4, now, {bridge = 0.5})
end
local whole, names = split:snapshot(), {}
for index = 1, 4 do
    local name, recent, minute = split:summary(index)
    if not name then
        assert(index == 4, "summary ended early")
        break
    end
    names[#names + 1] = name
    assert(recent.count == whole.last10s[name].count and recent.p95 == whole.last10s[name].p95)
    assert(minute.avg == whole.last60s[name].avg and minute.max == whole.last60s[name].max)
    assert(#minute.stages == #whole.last60s[name].stages)
end
assert(table.concat(names, ",") == "pump,frameCost,frameGap")
assert(whole.last60s.frameGap.p95 == 16 and whole.last60s.frameCost.p95 == 1)
assert(whole.last60s.pump.p95 == 3)

-- The count-based p95 equals the p95 of the sorted samples.
now = 0
local seed, reference, values = 7, Perf.new{clock = clock}, {}
for index = 1, 500 do
    seed = (seed * 1103515245 + 12345) % 2147483648
    local ms = (seed % 23) / 2
    now = index / 60
    reference:frameGap(ms, now)
    values[#values + 1] = ms
end
table.sort(values)
assert(reference:snapshot().last60s.frameGap.p95 == values[math.ceil(#values * 0.95)])


now = 0
local sustained = Perf.new{clock = clock}
for i = 1, 3600 do
    now = i / 60
    sustained:frameGap(i <= 1800 and 12 or 1, now)
end
local full = sustained:snapshot().last60s.frameGap
assert(full.count == 3600 and full.p95Samples == 3600 and full.p95 == 12)
