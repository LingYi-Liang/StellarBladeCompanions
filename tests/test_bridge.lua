package.path = "runtime/Scripts/?.lua;" .. package.path
local Bridge = require("sc_bridge")
local Json = require("sc_json")
local Log = require("sc_log")

local now, files, writes, totalWrites = 0, {}, {}, 0
local failStage, failCommit
local function clock() return now end
local function epoch() return 1700000000 + now end
local function publish(path, data)
    writes[path] = (writes[path] or 0) + 1
    files[path] = data
    return true
end
local fs = {
    exists = function(path) return files[path] ~= nil end,
    read = function(path, limit)
        local content = files[path]
        if content and #content <= limit then return content end
    end,
    claim = function(source, dest)
        if not files[source] or files[dest] then return false end
        files[dest], files[source] = files[source], nil
        return true
    end,
    remove = function(path) files[path] = nil; return true end,
    writeAtomic = function(path, data)
        totalWrites = totalWrites + 1
        return publish(path, data)
    end,
    stageAtomic = function(path, data)
        totalWrites = totalWrites + 1
        if failStage == path then return nil, "stage failed" end
        files[path .. ".tmp"] = data
        return true
    end,
    commitAtomic = function(path)
        totalWrites = totalWrites + 1
        if failCommit == path then return nil, "commit failed" end
        local data = assert(files[path .. ".tmp"])
        files[path .. ".tmp"] = nil
        return publish(path, data)
    end,
}
local log = Log.new{clock = clock, sink = function() end}
local summaries, executions = 0, 0
local perf = {summary = function(_, index)
    if index > 1 then return nil end
    summaries = summaries + 1
    return "pump", {avg = 1.2355, stages = Json.array()}, {avg = 2.5, stages = Json.array()}
end}
local function new()
    return Bridge.new{root = "rt", version = "2.0.0-dev", flavor = "dev",
        fs = fs, log = log, clock = clock, epoch = epoch, perf = perf}
end
local bridge = new()
assert(bridge.session:match("^[a-f0-9]+$") and #bridge.session == 16)

local context = {}
local function pump(writeSlot)
    local before = totalWrites
    bridge:pump(context, writeSlot)
    assert(totalWrites - before <= 1, "more than one file written in one pump")
end
local function issue(id, cmd, args, issued, session)
    files["rt/inbox.json"] = Json.encode({
        id = id, cmd = cmd, args = args, issued = issued or epoch(), session = session or bridge.session,
    })
end
local function read(name)
    return assert(Json.decode(assert(files["rt/" .. name .. ".json"])))
end
local function nextAck(id)
    local previous = writes["rt/ack.json"] or 0
    for _ = 1, 8 do
        pump()
        if writes["rt/ack.json"] ~= previous then
            local ack = read("ack")
            assert(ack.id == id)
            return ack
        end
    end
    error("ack not written for command " .. id)
end

local encode, encodes = Json.encode, 0
Json.encode = function(value)
    encodes = encodes + 1
    return encode(value)
end
bridge:setSection("world", {state = "playable"})
pump(function() return false end)
assert(totalWrites == 0)
pump()
assert(not files["rt/heartbeat.txt"] and files["rt/heartbeat.txt.tmp"])
pump(function() return false end)
assert(totalWrites == 1 and not files["rt/heartbeat.txt"])
pump()
assert(files["rt/heartbeat.txt"] == bridge.session .. " 1700000000 1\n")
pump()
assert(not files["rt/status.json"] and files["rt/status.json.tmp"])
pump()
local state = read("status")
assert(state.protocol == 2 and state.build == "2.0.0-dev" and state.session == bridge.session)
assert(state.world.state == "playable" and state.perf.last10s.pump.avg == 1.24)
assert(state.perf.last60s.pump.avg == 2.5)
assert(files["rt/status.json"]:match('"stages":%[%]'))
local cleanWrites = totalWrites
pump()
assert(encodes == 1 and totalWrites == cleanWrites, "clean status encoded or written")
bridge:setSection("world", {state = "playable"})
now = 1.99
pump()
assert(summaries == 1 and writes["rt/status.json"] == 1 and writes["rt/heartbeat.txt"] == 1)
assert(encodes == 2, "dirty status must be encoded once and compared")
now = 2
pump()
assert(summaries == 1 and encodes == 2 and writes["rt/status.json"] == 1)
now = 2.999
pump()
assert(writes["rt/heartbeat.txt"] == 1)
now = 3
pump()
assert(writes["rt/heartbeat.txt"] == 1 and files["rt/heartbeat.txt.tmp"])
pump()
assert(writes["rt/heartbeat.txt"] == 2)
now = 29.999
pump()
pump()
assert(summaries == 1 and encodes == 2 and writes["rt/status.json"] == 1)
now = 30
pump()
assert(summaries == 2 and encodes == 2, "a pump that summarized perf must not also encode")
pump()
assert(summaries == 2 and encodes == 3 and writes["rt/status.json"] == 1)
bridge:setSection("world", {state = "paused"})
pump(function() return false end)
assert(encodes == 4 and writes["rt/status.json"] == 1)
pump()
assert(encodes == 4 and writes["rt/status.json"] == 1 and files["rt/status.json.tmp"])
pump()
assert(encodes == 4 and writes["rt/status.json"] == 2 and read("status").world.state == "paused")
Json.encode = encode

bridge:setSection("world", {state = "cutscene"})
failStage = "rt/status.json"
pump()
assert(read("status").world.state == "paused" and not files["rt/status.json.tmp"])
failStage = nil
now = 30.5
pump()
assert(files["rt/status.json.tmp"] and read("status").world.state == "paused")
failCommit = "rt/status.json"
pump()
assert(read("status").world.state == "paused" and writes["rt/status.json"] == 2)
failCommit = nil
bridge:setSection("world", {state = "playable"})
now = 31
pump()
bridge:setSection("world", {state = "travel"})
pump()
assert(read("status").world.state == "playable")
pump()
assert(read("status").world.state == "playable")
pump()
assert(read("status").world.state == "travel")

local heartbeatText, heartbeatWrites = files["rt/heartbeat.txt"], writes["rt/heartbeat.txt"]
now = 33
pump()
failCommit = "rt/heartbeat.txt"
pump()
assert(writes["rt/heartbeat.txt"] == heartbeatWrites and files["rt/heartbeat.txt"] == heartbeatText)
failCommit = nil
now = 35.999
pump()
assert(writes["rt/heartbeat.txt"] == heartbeatWrites)
now = 36
pump()
now = 36.1
pump()
assert(writes["rt/heartbeat.txt"] == heartbeatWrites + 1)
assert(files["rt/heartbeat.txt"] == bridge.session .. " 1700000036 " .. (heartbeatWrites + 1) .. "\n")
now = 39
pump()
assert(not files["rt/heartbeat.txt.tmp"])

bridge:handle("custom", function(args, ctx)
    assert(ctx == context and type(args.n) == "number")
    executions = executions + 1
    if args.n == 1 then issue("second", "custom", {n = 2}) end
    return true, "counted", "ok", Json.array{args.n, executions}
end)
issue("first", "custom", {n = 1})
local first = nextAck("first")
local firstText = files["rt/ack.json"]
assert(first.ok and first.data[1] == 1 and executions == 1 and fs.exists("rt/inbox.json"))
assert(nextAck("second").data[2] == 2 and executions == 2)

now = 50
issue("first", "custom", {n = 100}, 1700000000)
assert(nextAck("first").ok and files["rt/ack.json"] == firstText and executions == 2)
issue("wrong", "custom", {n = 100}, nil, "wrong-session")
local mismatch = nextAck("wrong")
assert(not mismatch.ok and mismatch.code == "session_mismatch" and mismatch.session == "wrong-session")
issue("old", "custom", {n = 100}, epoch() - 11)
assert(nextAck("old").code == "expired")
issue("future", "ping", {}, epoch() + 10)
assert(nextAck("future").code == "invalid_time")
issue("skewed", "ping", {}, epoch() + 2)
assert(nextAck("skewed").code == "pong", "two seconds of clock skew must be tolerated")
issue("ahead", "ping", {}, epoch() + 3)
assert(nextAck("ahead").code == "invalid_time")
issue("limit", "ping", {}, epoch() - 10)
local pong = nextAck("limit")
assert(pong.ok and pong.code == "pong" and pong.data.session == bridge.session)
assert(pong.data.perf.last10s.pump.avg == 1.24)
issue("unknown", "absent")
assert(nextAck("unknown").code == "unknown_command")
bridge:handle("error", function() error("handler failed") end)
issue("error", "error")
assert(nextAck("error").code == "handler_error")
local statusWrites = writes["rt/status.json"]
issue("status", "status_now")
local previousAck = files["rt/ack.json"]
pump() -- The incoming command takes priority over diagnostic journal writes.
assert(files["rt/status.json.tmp"] and writes["rt/status.json"] == statusWrites)
assert(files["rt/ack.json"] == previousAck and fs.exists("rt/inbox.processing.json"))
pump() -- Commit the requested status.
assert(writes["rt/status.json"] == statusWrites + 1 and files["rt/ack.json"] == previousAck)
assert(nextAck("status").ok and writes["rt/status.json"] == statusWrites + 1)

local initialWrite = fs.writeAtomic
local firstAttempt = true
fs.writeAtomic = function(path, data)
    if path == "rt/ack.json" and firstAttempt then
        firstAttempt = false
        return nil, "locked for testing"
    end
    return initialWrite(path, data)
end
issue("retry", "custom", {n = 3})
pump()
assert(executions == 3 and fs.exists("rt/inbox.processing.json"))
assert(nextAck("retry").ok and executions == 3)
fs.writeAtomic = initialWrite

for index = 1, 205 do
    now = now + 0.01
    local id = "journal" .. index
    issue(id, "ping")
    assert(nextAck(id).ok)
end
pump()
local lineCount = 0
for _ in files["rt/journal.tsv"]:gmatch("[^\n]+") do lineCount = lineCount + 1 end
assert(lineCount == 200 and not files["rt/journal.tsv"]:find("\tjournal1\t", 1, true))
issue("first", "ping", {}, epoch() - 11)
assert(nextAck("first").code == "expired", "old ack should have been evicted")

local oldSession = bridge.session
issue("leftover", "custom", {n = 100})
assert(fs.claim("rt/inbox.json", "rt/inbox.processing.json"))
bridge = new()
assert(oldSession ~= bridge.session)
local interrupted = nextAck("leftover")
assert(not interrupted.ok and interrupted.code == "interrupted" and interrupted.session == oldSession)
assert(executions == 3 and not fs.exists("rt/inbox.processing.json"))
pump()
assert(files["rt/journal.tsv"]:find("\tleftover\t" .. oldSession .. "\tcustom\tinterrupted", 1, true))

bridge:setSection("perf", {avg = 0.4923, stages = Json.array()})
local perfStarted = now
pump()
pump()
assert(read("status").perf.last10s.pump.avg == 1.24)
local perfWrites = writes["rt/status.json"]
now = perfStarted + 29.999
pump()
pump()
assert(writes["rt/status.json"] == perfWrites and read("status").perf.last10s.pump.avg == 1.24)
now = perfStarted + 30
pump()
pump()
assert(writes["rt/status.json"] == perfWrites + 1 and read("status").perf.avg == 0.49)

local begins, polls, ready = 0, 0, false
bridge:handle("delayed", function(args)
    begins = begins + 1
    return function(ctx)
        assert(ctx == context)
        polls = polls + 1
        if ready then return true, "ok", "", {value = args.value} end
    end
end)
issue("delayed-id", "delayed", {value = 7})
local previous = files["rt/ack.json"]
for index = 1, 3 do
    bridge:setSection("companions", {distance = index})
    pump()
end
assert(begins == 1 and polls == 2 and files["rt/ack.json"] == previous)
assert(fs.exists("rt/inbox.processing.json"))
issue("waiting-next", "ping")
pump()
assert(fs.exists("rt/inbox.json"))
ready = true
assert(nextAck("delayed-id").data.value == 7)
assert(nextAck("waiting-next").code == "pong")
issue("delayed-id", "delayed", {value = 100})
assert(nextAck("delayed-id").data.value == 7 and begins == 1)

bridge:handle("broken_poll", function()
    return function() error("continuation failed") end
end)
issue("broken", "broken_poll")
assert(nextAck("broken").code == "handler_error")
issue("after-broken", "ping")
assert(nextAck("after-broken").ok)

-- A perf snapshot is spread over pumps: one series per pump, and the status
-- is encoded only on a later pump that did not also summarize.
local series, summarized = {"pump", "frameCost", "frameGap"}, {}
local spread = Bridge.new{root = "spread", version = "2.1.1", flavor = "release",
    fs = fs, log = log, clock = clock, epoch = epoch, perf = {summary = function(_, index)
        local name = series[index]
        if not name then return nil end
        summarized[#summarized + 1] = name
        return name, {avg = index}, {avg = index * 10}
    end}}
local spreadEncodes = 0
Json.encode = function(value)
    spreadEncodes = spreadEncodes + 1
    return encode(value)
end
for step = 1, #series do
    local before = totalWrites
    spread:pump(context)
    assert(#summarized == step and totalWrites - before <= 1, "one series and one write per pump")
    assert(spreadEncodes == 0, "status encoded while perf was being summarized")
end
spread:pump(context)
assert(spreadEncodes == 1 and files["spread/status.json.tmp"] and #summarized == #series)
spread:pump(context)
local spreadStatus = assert(Json.decode(files["spread/status.json"]))
assert(spreadStatus.perf.last10s.pump.avg == 1 and spreadStatus.perf.last10s.frameGap.avg == 3)
assert(spreadStatus.perf.last60s.frameCost.avg == 20)
Json.encode = encode

-- Without an injected epoch, protocol stamps read the wall clock afresh, so
-- they stay comparable with the desktop's clock for a whole session.
local wall = Bridge.new{root = "wall", version = "2.1.1", flavor = "release", fs = fs, log = log, clock = clock}
wall:pump(context)
local stamp = tonumber(assert(files["wall/heartbeat.txt.tmp"]):match("^%x+ (%d+) 1\n$"))
assert(stamp and math.abs(stamp - os.time()) <= 1, "heartbeat must carry the current wall-clock second")

-- An optional journal failure must not block inbox claims or heartbeat publication.
do
    local attempts, original = 0, fs.writeAtomic
    fs.writeAtomic = function(path, data)
        if path == "rt/journal.tsv" then attempts = attempts + 1; return nil, "sharing violation" end
        return original(path, data)
    end
    issue("journal-lock-first", "ping")
    assert(nextAck("journal-lock-first").ok)
    for _ = 1, 310 do now = now + 0.1; pump() end
    issue("journal-lock-next", "ping")
    assert(nextAck("journal-lock-next").code == "pong" and attempts > 0 and attempts <= 12)
    fs.writeAtomic = original
end

do
    failStage = "rt/status.json"
    issue("forced-status-lock", "status_now")
    for _ = 1, 35 do now = now + 0.1; pump() end
    assert(read("ack").id == "forced-status-lock" and read("ack").code == "status_unavailable")
    issue("after-status-lock", "ping")
    assert(nextAck("after-status-lock").ok)
    failStage = nil
end
