-- Loop.new{log, perf, clock?}; :pump(name, fn) registers an ordered phase.
-- :frame(fn, {name?}) -> cancel; a true return removes that task.
-- :start([intervalMs]) -> true or nil, reason; :stop(); :frameMode() -> mode.
-- :trackHook(path, preId, postId) -> handle; :dropHook(handle) removes a hook.
-- :ownCleanup(fn) registers teardown work.
-- Loop.clear() disables the old generation and releases its native handles.
local Loop = {}
Loop.__index = Loop
local REGISTRY = "__StellarCompanionsHandles"
local REUSED_TIMERS = "__StellarCompanionsReusedTimers"

local function trace(reason)
    local ok, message = pcall(tostring, reason)
    message = ok and message or "<unprintable error>"
    return {message = message, traceback = debug.traceback(message, 2)}
end

local function callable(fn)
    local kind = type(fn)
    return kind == "function" or kind == "userdata"
end

local function unhook(registry, hook)
    if not callable(UnregisterHook) then return false end
    local ok, reason = pcall(UnregisterHook, hook.path, hook.preId, hook.postId)
    if not ok or reason == false then
        registry.log:write("cancel-hook", "Hook removal: " .. tostring(reason))
        return false
    end
    return true
end

local function dispose(registry)
    if not registry then return end
    registry.active = false
    if registry.dispatcher then
        registry.dispatcher.owner = nil
    end
    -- Never call CancelDelayedAction while executing inside a UE4SS DelayedAction callback:
    -- UE4SS v3.0.1 iterates std::vector<DelayedAction> without re-entrancy guards (0xc0000374).
    if registry.inCallback and registry.dispatcher then
        rawset(_G, REUSED_TIMERS, registry.dispatcher)
    elseif callable(CancelDelayedAction) then
        for _, handle in ipairs(registry.timers) do
            local ok, reason = pcall(CancelDelayedAction, handle)
            if not ok or reason == false then registry.log:write("cancel-timer", "Timer cancellation: " .. tostring(reason)) end
        end
    end
    for _, hook in ipairs(registry.hooks) do unhook(registry, hook) end
    for _, cleanup in ipairs(registry.cleanups) do
        local ok, reason = pcall(cleanup)
        if not ok then registry.log:write("cleanup", tostring(reason)) end
    end
    registry.timers, registry.hooks, registry.cleanups, registry.dispatcher = {}, {}, {}, nil
end

function Loop.clear()
    local registry = rawget(_G, REGISTRY)
    rawset(_G, REGISTRY, nil)
    dispose(registry)
end

function Loop.new(options)
    return setmetatable({
        log = options.log, perf = options.perf, clock = options.clock or os.clock,
        registry = {active = false, timers = {}, hooks = {}, cleanups = {}, log = options.log},
        phases = {}, phaseTimes = {}, frameTimes = {}, tasks = {}, activeTasks = 0, mode = "stopped",
    }, Loop)
end

function Loop:pump(name, fn)
    assert(type(name) == "string" and type(fn) == "function", "expected pump phase name and function")
    for _, phase in ipairs(self.phases) do
        assert(phase.name ~= name, "pump phase already registered: " .. name)
    end
    self.phases[#self.phases + 1] = {name = name, fn = fn}
end

function Loop:trackHook(path, preId, postId)
    local handle = {path = path, preId = preId, postId = postId}
    self.registry.hooks[#self.registry.hooks + 1] = handle
    return handle
end

function Loop:dropHook(handle)
    for index, hook in ipairs(self.registry.hooks) do
        if hook == handle and unhook(self.registry, hook) then
            table.remove(self.registry.hooks, index)
            return true
        end
    end
    return false
end

function Loop:ownCleanup(fn)
    self.registry.cleanups[#self.registry.cleanups + 1] = fn
end

local function deactivate(self, task)
    if not task.live then return end
    task.live = false
    self.activeTasks = self.activeTasks - 1
    self.tasksDirty = true
end

local function compact(self)
    if not self.tasksDirty then return end
    local tasks, write = self.tasks, 1
    for read = 1, #tasks do
        if tasks[read].live then
            tasks[write] = tasks[read]
            write = write + 1
        end
    end
    for index = write, #tasks do tasks[index] = nil end
    self.tasksDirty = false
end

function Loop:frame(fn, opts)
    assert(type(fn) == "function", "expected frame task function")
    local task = {fn = fn, name = (opts and opts.name) or "frame", live = true}
    self.tasks[#self.tasks + 1] = task
    self.activeTasks = self.activeTasks + 1
    return function()
        deactivate(self, task)
        if not self.inFrame then compact(self) end
    end
end

function Loop:runPump()
    local started = self.clock()
    for _, phase in ipairs(self.phases) do
        local before = self.clock()
        local ok, reason = xpcall(phase.fn, trace)
        self.phaseTimes[phase.name] = (self.clock() - before) * 1000
        if not ok then
            self.log:write("pump:" .. phase.name, "Pump " .. phase.name .. ": " .. reason.traceback, reason.message)
        end
    end
    self.log:flush()
    self.perf:report()
    self.perf:pump((self.clock() - started) * 1000, started, self.phaseTimes)
end

function Loop:runFrame()
    local started = self.clock()
    if self.lastFrame then self.perf:frameGap((started - self.lastFrame) * 1000, started) end
    self.lastFrame = started
    if self.activeTasks == 0 then return end
    self.inFrame = true
    local timings = self.frameTimes
    for name in pairs(timings) do timings[name] = nil end
    for index = 1, #self.tasks do
        local task = self.tasks[index]
        if task.live then
            local before = self.clock()
            local ok, result = xpcall(task.fn, trace, started)
            timings[task.name] = (timings[task.name] or 0) + (self.clock() - before) * 1000
            if not ok then
                self.log:write("frame:" .. task.name, "Frame " .. task.name .. ": " .. result.traceback, result.message)
            end
            if ok and result == true then deactivate(self, task) end
        end
    end
    self.inFrame = false
    compact(self)
    self.perf:frameCost((self.clock() - started) * 1000, started, timings)
end

local function schedule(registry, scheduler, delay, callback)
    local ok, handle = pcall(scheduler, delay, callback)
    if not ok then return nil, tostring(handle) end
    if type(handle) ~= "number" or handle == 0 then return nil, "no delayed-action handle" end
    registry.timers[#registry.timers + 1] = handle
    return true
end

function Loop:start(intervalMs)
    local registry = self.registry
    if registry.active then return true end
    Loop.clear()
    if not callable(LoopInGameThreadWithDelay) or not callable(CancelDelayedAction) then
        dispose(registry)
        return nil, "game-thread timer scheduling or cancellation is unavailable"
    end

    local wantedInterval = intervalMs or 100
    local reused = rawget(_G, REUSED_TIMERS)
    if reused and reused.intervalMs == wantedInterval then
        rawset(_G, REUSED_TIMERS, nil)
        reused.owner = self
        reused.registry = registry
        registry.dispatcher = reused
        registry.timers = reused.timers
        self.mode = reused.mode
        registry.active = true
        rawset(_G, REGISTRY, registry)
        return true
    end

    local dispatcher = {owner = self, registry = registry, intervalMs = wantedInterval, timers = {}}
    local ok, reason = schedule(dispatcher, LoopInGameThreadWithDelay, wantedInterval, function()
        local activeReg = dispatcher.registry
        local activeOwner = dispatcher.owner
        if activeReg and activeReg.active and activeOwner then
            activeReg.inCallback = true
            local ran, err = pcall(activeOwner.runPump, activeOwner)
            activeReg.inCallback = false
            if not ran then error(err) end
        end
    end)
    if not ok then dispose(registry); return nil, reason end

    local function frameCallback()
        local activeReg = dispatcher.registry
        local activeOwner = dispatcher.owner
        if activeReg and activeReg.active and activeOwner then
            activeReg.inCallback = true
            local ran, err = pcall(activeOwner.runFrame, activeOwner)
            activeReg.inCallback = false
            if not ran then error(err) end
        end
    end
    if EngineTickAvailable ~= false and callable(LoopInGameThreadAfterFrames) then
        ok, reason = schedule(dispatcher, LoopInGameThreadAfterFrames, 1, frameCallback)
        if not ok then self.log:write("frame-scheduler", "Frame timer unavailable: " .. reason) end
    else
        ok = false
    end
    self.mode = ok and "engine_tick" or "delay_16ms"
    if not ok then ok, reason = schedule(dispatcher, LoopInGameThreadWithDelay, 16, frameCallback) end
    if not ok then
        registry.timers = dispatcher.timers
        self.mode = "stopped"
        dispose(registry)
        return nil, reason
    end

    dispatcher.mode = self.mode
    registry.dispatcher = dispatcher
    registry.timers = dispatcher.timers
    registry.active = true
    rawset(_G, REGISTRY, registry)
    return true
end

function Loop:frameMode()
    return self.registry.active and self.mode or "stopped"
end

function Loop:stop()
    if rawget(_G, REGISTRY) == self.registry then
        Loop.clear()
    else
        dispose(self.registry)
    end
end

return Loop
