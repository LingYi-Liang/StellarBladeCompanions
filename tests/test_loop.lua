package.path = "runtime/Scripts/?.lua;" .. package.path
local Loop = require("sc_loop")
local Log = require("sc_log")
local Perf = require("sc_perf")
local current, registered, canceled, unhooked = 0, {}, {}, {}
local function register(kind, interval, callback)
    local id = #registered + 1
    registered[id] = {kind = kind, interval = interval, callback = callback}
    return id
end
LoopInGameThreadWithDelay = function(interval, callback) return register("delay", interval, callback) end
LoopInGameThreadAfterFrames = function(interval, callback) return register("frames", interval, callback) end
CancelDelayedAction = function(id) canceled[#canceled + 1] = id; return true end
UnregisterHook = function(...) unhooked = {...} end
EngineTickAvailable = true

local now = function() return current end
local output = {}
local log = Log.new{clock = now, sink = function(line) output[#output + 1] = line end}
local perf = Perf.new{clock = now, log = log}
local loop = Loop.new{clock = now, log = log, perf = perf}
local executions, cleaned = {}, 0
loop:pump("world", function()
    current = current + 0.0004
    executions[#executions + 1] = "world"
    error("phase failed")
end)
loop:pump("bridge", function()
    current = current + 0.0003
    executions[#executions + 1] = "bridge"
end)
loop:pump("lab", function()
    error(setmetatable({}, {__tostring = function() error("bad tostring") end}))
end)
loop:trackHook("/Script/Test:Hook", 31, 32)
loop:ownCleanup(function() cleaned = cleaned + 1 end)
assert(loop:start() and loop:start() and #registered == 2)
assert(loop:frameMode() == "engine_tick")
assert(registered[1].interval == 100 and registered[2].kind == "frames" and registered[2].interval == 1)
registered[1].callback()
for _ = 1, 2 do registered[1].callback() end
assert(table.concat(executions, ",") == "world,bridge,world,bridge,world,bridge")
assert(#output == 2 and output[1]:match("phase failed") and output[2]:match("unprintable error"))
local snapshot = perf:snapshot().last10s
assert(snapshot.pump.count == 3 and math.abs(snapshot.pump.avg - 0.7) < 0.00001)
assert(snapshot.pump.stages[1].name == "world" and snapshot.pump.stages[2].name == "bridge")

local invoked = 0
local cancel
loop:frame(function()
    cancel()
    loop:frame(function(started)
        assert(started == current)
        current = current + 0.0001
        invoked = invoked + 1
        return true
    end, {name = "keys"})
    return true
end)
cancel = loop:frame(function() error("canceled task still ran") end)
local frameStart = current
registered[2].callback()
assert(invoked == 0)
current = frameStart + 0.016
registered[2].callback()
current = frameStart + 0.036
registered[2].callback()
local frames = perf:snapshot().last10s
assert(invoked == 1 and frames.frameCost.count == 2 and frames.frameGap.count == 2)
assert(math.abs(frames.frameGap.avg - 18) < 0.00001)
assert(frames.frameCost.stages[1].name == "keys" and math.abs(frames.frameCost.stages[1].sum - 0.1) < 0.00001)

local removable = loop:trackHook("/Script/Test:Removable", 33, 34)
assert(loop:dropHook(removable) and not loop:dropHook(removable))
assert(unhooked[1] == "/Script/Test:Removable" and unhooked[2] == 33 and unhooked[3] == 34)

local replacement = Loop.new{clock = now, log = log, perf = perf}
EngineTickAvailable = false
assert(replacement:start(125) and replacement:frameMode() == "delay_16ms")
assert(cleaned == 1 and table.concat(canceled, ",") == "1,2")
assert(unhooked[1] == "/Script/Test:Hook" and unhooked[2] == 31 and unhooked[3] == 32)
assert(registered[3].interval == 125 and registered[4].kind == "delay" and registered[4].interval == 16)
registered[4].callback()
current = current + 0.016
registered[4].callback()
local idleFrames = perf:snapshot().last10s
assert(idleFrames.frameCost.count == 2 and idleFrames.frameGap.count == 3)
assert(math.abs(idleFrames.frameGap.max - 20) < 0.00001)
registered[1].callback()
assert(#executions == 6 and loop:frameMode() == "stopped")
replacement:stop()
assert(table.concat(canceled, ",") == "1,2,3,4")

EngineTickAvailable = true
LoopInGameThreadAfterFrames = function() error("engine tick unavailable") end
local fallback = Loop.new{clock = now, log = log, perf = perf}
assert(fallback:start() and fallback:frameMode() == "delay_16ms")
Loop.clear()
assert(table.concat(canceled, ",") == "1,2,3,4,5,6")

-- Re-entrant reload from inside a live timer callback must reuse native handles
-- without calling CancelDelayedAction or LoopInGameThread* mid-iteration.
do
    local reentrantHit = 0
    local first = Loop.new{clock = now, log = log, perf = perf}
    local second = Loop.new{clock = now, log = log, perf = perf}
    second:pump("reloaded", function() reentrantHit = reentrantHit + 1 end)
    first:pump("reload", function()
        assert(second:start(100))
    end)
    assert(first:start(100))
    local regBefore, cancelBefore = #registered, #canceled
    registered[regBefore - 1].callback()
    assert(#registered == regBefore and #canceled == cancelBefore,
        "re-entrant reload inside callback must not mutate native timer array")
    registered[regBefore - 1].callback()
    assert(reentrantHit == 1)
    Loop.clear()
    assert(#canceled == cancelBefore + 2)
end
