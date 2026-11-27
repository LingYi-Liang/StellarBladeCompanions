-- Lab.new{root, world, perf, log, bridge, loop, runtime?, companions?, clock?, epoch?, fs?}
-- lab:pump(writeSlot?) claims one job, checks its deadline, and publishes finished results.
-- lab:hasPendingWrite() reports whether a finished result is waiting for a write slot.
-- Job scripts start with "--@id <id>" and receive ctx, sc, kit, out(...), value(v),
-- keep(timeoutMs), done(), every(ms, fn), after(ms, fn), and frame(fn).
-- Scheduling helpers return cancellation functions. Callbacks receive elapsed job
-- milliseconds. Returning true ends a recurring callback. after runs once.
-- keep starts the deadline after the synchronous script returns.
local fs = require("sc_fs")
local json = require("sc_json")
local kit = require("sc_kit")

local Lab = {}
Lab.__index = Lab
local MAX_LINES = 4000
local MAX_BYTES = 1024 * 1024
local DEFAULT_TIMEOUT = 30000
local MAX_TIMEOUT = 120000

local function describe(value)
    local ok, message = pcall(tostring, value)
    return ok and message or "<unprintable error>"
end

local function captureError(errorValue)
    local message = describe(errorValue)
    return {message = message, traceback = debug.traceback(message, 2)}
end

local function validDuration(ms, allowZero)
    return type(ms) == "number" and ms == ms and ms < math.huge
        and (ms > 0 or allowZero and ms == 0)
end

local function readId(source)
    local header = source:match("^([^\n]*)"):gsub("\r$", "")
    return header:match("^%-%-@id ([A-Za-z0-9_-]+)$")
end

function Lab.new(options)
    return setmetatable({
        root = options.root,
        jobPath = options.root .. "/job.lua",
        runningPath = options.root .. "/running.lua",
        sc = {world = options.world, perf = options.perf, log = options.log,
            bridge = options.bridge, loop = options.loop, runtime = options.runtime, companions = options.companions},
        fs = options.fs or fs,
        clock = options.clock or os.clock,
        epoch = options.epoch or os.time, -- Result timestamps only, never scheduling.
        inspectRunning = true,
    }, Lab)
end

function Lab:newTask(id)
    return {
        id = id,
        resultPath = self.root .. "/result-" .. id .. ".json",
        started = self.epoch(),
        startClock = self.clock(),
        syncMs = 0,
        maxStepMs = 0,
        lines = json.array(),
        bytes = 0,
        value = json.null,
        callbacks = {},
    }
end

function Lab:finish(task, failure)
    local elapsed = (self.clock() - task.startClock) * 1000
    task.complete = true
    for _, cancel in pairs(task.callbacks) do cancel() end
    task.callbacks = {}
    task.result = {
        id = task.id,
        ok = failure == nil,
        error = failure and failure.message or json.null,
        traceback = failure and failure.traceback or json.null,
        syncMs = task.syncMs,
        totalMs = elapsed,
        maxStepMs = task.maxStepMs,
        lines = task.lines,
        value = task.value,
        started = task.started,
        finished = self.epoch(),
    }
end

function Lab:settle(task)
    if task.complete then return true end
    if task.deadline and self.clock() >= task.deadline then
        self:finish(task, {message = "lab job timed out"})
        return true
    end
    if task.done then
        self:finish(task)
        return true
    end
    return false
end

function Lab:environment(task)
    local env = setmetatable({
        ctx = self.sc.world:get(),
        sc = self.sc,
        kit = kit,
    }, {__index = _G})

    function env.out(...)
        if task.complete or #task.lines >= MAX_LINES or task.bytes >= MAX_BYTES then return end
        local parts = {}
        local bytes = 1
        for i = 1, select("#", ...) do
            local part = tostring((select(i, ...)))
            bytes = bytes + #part + (i > 1 and 1 or 0)
            if task.bytes + bytes > MAX_BYTES then return end
            parts[i] = part
        end
        task.lines[#task.lines + 1] = table.concat(parts, "\t")
        task.bytes = task.bytes + bytes
    end

    function env.value(v)
        if task.complete then return end
        -- Capture the value now while UE wrappers are live, and detach Lua tables.
        local decoded, reason = json.decode(json.encode(v))
        if reason then error(reason, 2) end
        task.value = decoded
    end

    function env.keep(timeoutMs)
        if task.complete or task.deadline then return end
        if timeoutMs == nil then timeoutMs = DEFAULT_TIMEOUT end
        if not validDuration(timeoutMs, false) then error("keep requires a positive finite timeout", 2) end
        task.keepSeconds = math.min(timeoutMs, MAX_TIMEOUT) / 1000
    end

    function env.done()
        task.done = true
    end

    local function schedule(fn, ms, once)
        if type(fn) ~= "function" then error("lab callback must be a function", 3) end
        if task.complete then return function() end end
        local interval = ms and ms / 1000
        local nextAt = interval and self.clock() + interval
        local token = {}
        local cancel
        local function stop()
            if task.callbacks[token] == nil then return end
            task.callbacks[token] = nil
            cancel()
        end
        local function step()
            if self:settle(task) then return true end
            local now = self.clock()
            if nextAt and now < nextAt then return end
            if interval then nextAt = now + interval end

            local ok, result = xpcall(fn, captureError, (now - task.startClock) * 1000)
            task.maxStepMs = math.max(task.maxStepMs, (self.clock() - now) * 1000)
            if not ok then
                self:finish(task, result)
            else
                self:settle(task)
            end
            if task.complete or once or result == true then
                stop()
                return true
            end
        end
        cancel = self.sc.loop:frame(step, {name = "lab"})
        task.callbacks[token] = stop
        return stop
    end

    function env.every(ms, fn)
        if not validDuration(ms, false) then error("every requires a positive finite interval", 2) end
        return schedule(fn, ms, false)
    end

    function env.after(ms, fn)
        if not validDuration(ms, true) then error("after requires a non-negative finite delay", 2) end
        return schedule(fn, ms, true)
    end

    function env.frame(fn)
        return schedule(fn, nil, false)
    end

    return env
end

function Lab:execute(task, source)
    local function run()
        local chunk, reason = load(source, "=lab-" .. task.id, "t", self:environment(task))
        if not chunk then error(reason, 0) end
        chunk()
    end

    local begin = self.clock()
    local ok, failure = xpcall(run, captureError)
    task.syncMs = (self.clock() - begin) * 1000
    task.maxStepMs = task.syncMs
    if not ok then
        self:finish(task, failure)
    elseif task.keepSeconds and not task.done then
        task.deadline = self.clock() + task.keepSeconds
    else
        self:finish(task)
    end
end

function Lab:claim()
    if self.inspectRunning then
        self.inspectRunning = false
        if self.fs.exists(self.runningPath) then self.claimed = "interrupted" end
    end
    if not self.claimed and self.fs.exists(self.jobPath) and self.fs.claim(self.jobPath, self.runningPath) then
        self.claimed = "new"
    end
    if not self.claimed then return end

    local source, reason = self.fs.read(self.runningPath)
    if not source then
        if self.sc.log then self.sc.log:write("lab-read", "Lab job read failed: " .. describe(reason)) end
        if not self.fs.exists(self.runningPath) then self.claimed = nil end
        return
    end
    local claimed = self.claimed
    self.claimed = nil
    local id = readId(source)
    if not id then
        if self.sc.log then self.sc.log:write("lab-id", "Lab job has an invalid ID header") end
        self.task = {complete = true}
        return
    end

    local task = self:newTask(id)
    self.task = task
    if self.fs.exists(task.resultPath) then
        task.complete = true
    elseif claimed == "interrupted" then
        self:finish(task, {message = "lab job interrupted by runtime reload"})
    else
        self:execute(task, source)
    end
end

function Lab:pump(writeSlot)
    if not self.task then self:claim() end
    local task = self.task
    if not task then return end
    if not self:settle(task) then return end
    if task.result then
        if writeSlot and not writeSlot() then return end
        task.resultText = task.resultText or json.encode(task.result)
        local ok, reason = self.fs.writeAtomic(task.resultPath, task.resultText)
        if not ok then
            if self.sc.log then self.sc.log:write("lab-result", "Lab result write failed: " .. describe(reason)) end
            return
        end
        task.result, task.resultText = nil, nil
    end
    local removed, reason = self.fs.remove(self.runningPath)
    if removed then
        self.task = nil
    elseif self.sc.log then
        self.sc.log:write("lab-cleanup", "Lab job cleanup failed: " .. describe(reason))
    end
end

function Lab:hasPendingWrite()
    return self.task ~= nil and self.task.result ~= nil
end

return Lab
