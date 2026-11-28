-- UE4SS entry point. Locate the deployment root and wire the game-thread phases.
local BUILD_FLAVOR = "dev"
local BUILD_VERSION = "2.3.5"

for name in pairs(package.loaded) do
    if type(name) == "string" and name:sub(1, 3) == "sc_" then package.loaded[name] = nil end
end

local source = debug.getinfo(1, "S").source
local scriptPath = source:sub(1, 1) == "@" and source:sub(2):gsub("\\", "/") or ""
local modFolder = scriptPath:match("^(.*)/Scripts/[^/]+$")
if scriptPath:match("^Scripts/[^/]+$") then modFolder = "." end
if not modFolder then
    print("[SC] Cannot locate the mod folder")
    return
end

local scriptPattern = modFolder .. "/Scripts/?.lua"
if package.path:sub(1, #scriptPattern + 1) ~= scriptPattern .. ";" then
    package.path = scriptPattern .. ";" .. package.path
end

local Loop = require("sc_loop")
Loop.clear()
local Log = require("sc_log")
local Perf = require("sc_perf")
local World = require("sc_world")
local Bridge = require("sc_bridge")
local Fs = require("sc_fs")
local Config = require("sc_config")
local Companions = require("sc_companions")
local Keys = require("sc_keys")

local log = Log.new()
local root = modFolder .. "/Runtime"
local labRoot = root .. "/dev/lab"

local EACCES = 13
local function directoryExists(path)
    -- The same-path rename is a no-op; on POSIX the /. suffix also rejects files.
    -- Windows refuses it with EACCES while any handle to a file inside is open,
    -- which still proves the folder exists.
    local renamed, _, code = os.rename(path .. "/.", path .. "/.")
    return renamed == true or code == EACCES
end

if not directoryExists(root) then
    log:write("runtime-folder", "Runtime directory missing. Install with dev_deploy.py.")
    return
end

local perf = Perf.new{log = log}
local loop = Loop.new{log = log, perf = perf}
local world = World.new{log = log, perf = perf}
local bridge = Bridge.new{root = root, version = BUILD_VERSION, flavor = BUILD_FLAVOR, log = log, perf = perf}
local handoffKey = "__StellarCompanionsSquadHandoff"
local config = Config.read(root)
local companions = Companions.new{root = root, session = bridge.session, log = log, loop = loop,
    config = config, epoch = bridge.epoch, handoff = rawget(_G, handoffKey)}
rawset(_G, handoffKey, nil)
loop:ownCleanup(function() rawset(_G, handoffKey, companions:handoff()) end)
local keys = Keys.new(_G, function(name, args) companions:queueKey(name, args) end, config)

local lab
if BUILD_FLAVOR == "dev" and Fs.exists(root .. "/dev/enabled") then
    if directoryExists(labRoot) then
        lab = require("sc_lab").new{root = labRoot, runtime = root, world = world, perf = perf, log = log,
            bridge = bridge, loop = loop, companions = companions}
    else
        log:write("lab-folder", "Lab directory missing. Install with dev_deploy.py.")
    end
end

local ctx, lastKey, lastState, lastReason
local wrote, reserveLab, alternate = false, false, false
local function takeWrite()
    if wrote then return false end
    wrote = true
    return true
end
local function bridgeWrite()
    return not reserveLab and takeWrite()
end

local function publishFeatures()
    local features = companions:features()
    if features then
        features.lab, features.frameMode = lab ~= nil, loop:frameMode()
        bridge:setSection("features", features)
    end
end

for _, name in ipairs(Companions.commands) do
    if name == "reload_config" then
        bridge:handle(name, function()
            config = Config.read(root)
            companions:configure(config)
            keys:configure(config)
            publishFeatures()
            if config.config_error then
                return Companions.reply(false, "config_error", {detail = config.config_error})
            end
            return Companions.reply(true, "ok")
        end)
    elseif name ~= "ping" and name ~= "status_now" then
        bridge:handle(name, function(args) return companions:command(name, args) end)
    end
end

loop:pump("world", function()
    wrote = false
    alternate = not alternate
    reserveLab = lab and alternate and lab:hasPendingWrite()
    local reason
    ctx = nil
    ctx, reason = world:get()
    local state = world:state()
    local key = ctx and ctx.worldKey
    if key == lastKey and state == lastState and reason == lastReason then return end
    lastKey, lastState, lastReason = key, state, reason
    bridge:setSection("world", {state = state, reason = reason, worldName = ctx and ctx.worldName,
        worldKey = key, map = ctx and ctx.map, lobby = ctx and ctx.lobby or false})
end)
loop:pump("companions", function()
    companions:pump(ctx, lastState, bridgeWrite)
    local status, events, guest, worldSpawns, guests = companions:status(true)
    if status then
        bridge:setSection("companions", status)
        bridge:setSection("guest", guest)
        bridge:setSection("guests", guests)
        bridge:setSection("worldSpawns", worldSpawns)
    end
    if events then bridge:setSection("events", events) end
    publishFeatures()
end)
loop:pump("bridge", function() bridge:pump(ctx, bridgeWrite) end)
if lab then loop:pump("lab", function() lab:pump(takeWrite) end) end

local lastKeyPoll = -math.huge
loop:frame(function(now)
    if now - lastKeyPoll < 0.015 then return end
    lastKeyPoll = now
    keys:tick(now, ctx and ctx.controller,
        lastState == "playable" and not world.mapChanged and companions.spawn == nil)
end, {name = "keys"})
world:watchMaps(loop)
local started, reason = loop:start(100)
if not started then
    log:write("startup-error", "Cannot start game-thread loops: " .. reason)
    return
end
publishFeatures()
log:write("startup", string.format("%s %s session=%s frame=%s",
    BUILD_VERSION, BUILD_FLAVOR, bridge.session, loop:frameMode()))
