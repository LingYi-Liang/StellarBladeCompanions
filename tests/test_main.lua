package.path = "runtime/Scripts/?.lua;" .. package.path
local Fs = require("sc_fs")
local Json = require("sc_json")
local lfs = require("lfs")
local fixture = assert(os.getenv("SC_TEST_TMP")):gsub("\\", "/")
for _, directory in ipairs({"Scripts", "Runtime", "Runtime/dev", "Runtime/dev/lab"}) do
    assert(lfs.mkdir(fixture .. "/" .. directory))
end
local entry = fixture .. "/Scripts/main.lua"
local runtime = fixture .. "/Runtime/"
assert(Fs.writeAtomic(entry, assert(Fs.read("runtime/Scripts/main.lua"))))
assert(Fs.writeAtomic(runtime .. "dev/enabled", ""))

local timers, cancels, mapRegistrations, now = {}, {}, 0, 0
os.clock = function() return now end
LoopInGameThreadWithDelay = function(interval, fn)
    timers[#timers + 1] = {interval, fn}
    return #timers
end
LoopInGameThreadAfterFrames = LoopInGameThreadWithDelay
EngineTickAvailable = true
CancelDelayedAction = function(id) cancels[#cancels + 1] = id; return true end
RegisterLoadMapPostHook = function() mapRegistrations = mapRegistrations + 1 end

local writes, loads, originalWrite = 0, 0, Fs.writeAtomic
local originalStage, originalCommit = Fs.stageAtomic, Fs.commitAtomic
package.preload.sc_fs = function()
    loads = loads + 1
    local fs = assert(loadfile("runtime/Scripts/sc_fs.lua"))()
    fs.writeAtomic = function(path, content)
        writes = writes + 1
        return originalWrite(path, content)
    end
    fs.stageAtomic = function(path, content)
        writes = writes + 1
        return originalStage(path, content)
    end
    fs.commitAtomic = function(path)
        writes = writes + 1
        return originalCommit(path)
    end
    return fs
end
local function pump(index)
    local prior = writes
    timers[index][2]()
    assert(writes - prior <= 1)
end

dofile(entry)
assert(#timers == 2 and timers[1][1] == 100 and timers[2][1] == 1)
pump(1)
assert(not Fs.exists(runtime .. "heartbeat.txt") and Fs.exists(runtime .. "heartbeat.txt.tmp"))
now = 0.1
pump(1)
assert(Fs.exists(runtime .. "heartbeat.txt") and not Fs.exists(runtime .. "heartbeat.txt.tmp"))
now = 0.2
pump(1)
-- The last perf series is summarized on this pump, so encoding waits a pump.
assert(not Fs.exists(runtime .. "status.json") and not Fs.exists(runtime .. "status.json.tmp"))
now = 0.3
pump(1)
assert(not Fs.exists(runtime .. "status.json") and Fs.exists(runtime .. "status.json.tmp"))
now = 0.4
pump(1)
local status = assert(Json.decode(assert(Fs.read(runtime .. "status.json"))))
assert(status.features.lab == true and status.features.frameMode == "engine_tick")
assert(loads == 1 and status.features.commands[1] == "summon")
assert(status.world.state == "none" and status.world.reason == "world_unavailable")
assert(Fs.read(runtime .. "status.json"):find('"companions":[]', 1, true))
assert(Fs.read(runtime .. "status.json"):find('"events":[]', 1, true))
assert(originalWrite(runtime .. "dev/lab/job.lua", '--@id entry-probe\nout("ready"); value(sc.bridge.session)\n'))
for step = 5, 7 do now = step / 10; pump(1) end
local result = assert(Json.decode(assert(Fs.read(runtime .. "dev/lab/result-entry-probe.json"))))
assert(result.ok and result.value == status.session and result.lines[1] == "ready")

dofile(entry)
assert(#timers == 4 and table.concat(cancels, ",") == "1,2" and mapRegistrations == 1)
assert(loads == 2)
local before = writes
pump(1)
assert(writes == before)
for _ = 1, 5 do pump(3) end
local nextStatus = assert(Json.decode(assert(Fs.read(runtime .. "status.json"))))
assert(nextStatus.session ~= status.session)

local function send(cmd, args)
    local id = "entry-" .. cmd
    assert(originalWrite(runtime .. "inbox.json", Json.encode{
        session = nextStatus.session, id = id, issued = os.time(), cmd = cmd, args = args,
    }))
    for _ = 1, 8 do
        now = now + 0.1
        pump(3)
        local ack = Json.decode(Fs.read(runtime .. "ack.json"))
        if ack and ack.id == id then return ack end
    end
    error("missing ack for " .. cmd)
end
assert(send("summon", {id = "tachy"}).code == "not_playable")
assert(originalWrite(runtime .. "config.json", '{"sprint":"invalid"}'))
assert(send("reload_config", {}).code == "config_error")
assert(send("status_now", {}).ok)
local updated = assert(Json.decode(Fs.read(runtime .. "status.json")))
assert(updated.features.config_error and #updated.events == 1)
local event = updated.events[1]
assert(event.seq == 1 and event.id == "tachy" and event.action == "summon" and event.code == "not_playable")
assert(math.abs(event.at - os.time()) < 5, "published notices use protocol epoch seconds")
assert(updated.guest == nil)
assert(send("summon_guest", {row = "N_Adam"}).code == "not_playable")
assert(send("dismiss_guest", {}).code == "not_playable")

local release = assert(Fs.read(entry)):gsub('BUILD_FLAVOR = "dev"', 'BUILD_FLAVOR = "release"')
assert(originalWrite(entry, release))
package.loaded.sc_lab, package.loaded.sc_kit = nil, nil
package.preload.sc_lab = function() error("release tried loading lab") end
package.preload.sc_kit = function() error("release tried loading kit") end
dofile(entry)
assert(#timers == 6 and table.concat(cancels, ",") == "1,2,3,4")
assert(loads == 3)
for _ = 1, 5 do pump(5) end
local releaseStatus = assert(Json.decode(assert(Fs.read(runtime .. "status.json"))))
assert(releaseStatus.flavor == "release" and releaseStatus.features.lab == false)

-- Another process reading a Runtime file (the assistant polling status) must not
-- make startup treat the folder as missing. Windows refuses the probe rename then.
local held = assert(io.open(runtime .. "status.json", "rb"))
dofile(entry)
held:close()
assert(#timers == 8 and table.concat(cancels, ",") == "1,2,3,4,5,6",
    "a busy Runtime folder stopped the game-thread loops from starting")
require("sc_loop").clear()
