-- Bridge.new{root, version, flavor, log, perf, clock?, epoch?, fs?}.
-- epoch() returns wall-clock Unix seconds (default os.time) and is used only for
-- protocol timestamps and command age; cadence uses clock().
-- perf:summary(index) -> name, last10s, last60s is read one series per pump
-- every 30 seconds and published as status.perf = {last10s, last60s}.
-- :handle(cmd, fn) registers fn(args, ctx) -> ok, code, message, data
-- or a continuation poll(ctx) with the same returns (nil while pending).
-- :setSection(name, value) publishes a section; call again to publish mutations.
-- :pump(ctx, [writeSlot]) advances at most one command and reserves at most
-- one writeSlot() for a publication or one stage of a split publication.
-- session is the current 16-digit hexadecimal session ID.
local Fs = require("sc_fs")
local Json = require("sc_json")
local Bridge = {}
Bridge.__index = Bridge
local COMMAND_LIMIT = 64 * 1024
local JOURNAL_LIMIT = 200
local ACK_LIMIT = 64
local PERF_INTERVAL = 30
local HEARTBEAT_INTERVAL = 3
local STATUS_RETRY_DELAY = 0.5
local COMMAND_LIFETIME = 10
-- Both sides floor independent wall-clock samples to whole seconds.
local FUTURE_TOLERANCE = 2
local STATUS, HEARTBEAT = "status.json", "heartbeat.txt"

local function handlerTrace(reason)
    local ok, message = pcall(tostring, reason)
    message = ok and message or "<unprintable error>"
    return {message = message, traceback = debug.traceback(message, 2)}
end

local function rounded(value, seen)
    if type(value) == "number" then return math.floor(value * 100 + 0.5) / 100 end
    if type(value) ~= "table" or rawequal(value, Json.null) then return value end
    if seen[value] then return seen[value] end
    local result = {}
    seen[value] = result
    local meta = getmetatable(value)
    if type(meta) == "table" then setmetatable(result, meta) end
    for key, item in next, value do rawset(result, key, rounded(item, seen)) end
    return result
end

function Bridge.new(options)
    local clock = options.clock or os.clock
    -- The desktop compares these stamps with its own wall clock. Reading it fresh
    -- keeps them aligned for a whole session; an anchor taken at load would drift.
    local epoch = options.epoch or os.time
    local session = string.format("%04x%04x%04x%04x",
        math.random(0, 0xffff) ~ (math.floor(epoch()) & 0xffff),
        math.random(0, 0xffff), math.random(0, 0xffff), math.random(0, 0xffff))
    local self = setmetatable({
        root = options.root, fs = options.fs or Fs, log = options.log, perf = options.perf,
        clock = clock, epoch = epoch, session = session,
        status = {protocol = 2, build = options.version, flavor = options.flavor, session = session},
        statusDirty = true, heartbeatAt = -math.huge, heartbeatSeq = 0, perfAt = -math.huge,
        handlers = {}, acks = {}, ackOrder = {}, ackHead = 0, journal = {},
    }, Bridge)
    self:handle("ping", function()
        return true, "pong", "pong", {session = session, perf = self.status.perf or {}}
    end)
    self:handle("status_now", function() return true, "ok", "" end)
    return self
end

function Bridge:handle(cmd, fn)
    assert(type(cmd) == "string" and cmd ~= "" and type(fn) == "function", "invalid command handler")
    assert(not self.handlers[cmd], "command handler already registered: " .. cmd)
    self.handlers[cmd] = fn
end

function Bridge:setSection(name, value)
    assert(type(name) == "string" and name ~= "", "invalid status section")
    assert(name ~= "protocol" and name ~= "session" and name ~= "build" and name ~= "flavor",
        "reserved status section")
    if name == "perf" then
        self.externalPerf, self.perfInput = true, value
    else
        self.status[name], self.statusDirty = value, true
    end
end

local function field(value)
    if type(value) ~= "string" then return "" end
    return value:gsub("[%z\1-\31]", " ")
end

function Bridge:remember(id, ack)
    if self.acks[id] then self.acks[id] = ack; return end
    self.ackHead = self.ackHead % ACK_LIMIT + 1
    local prior = self.ackOrder[self.ackHead]
    if prior then self.acks[prior] = nil end
    self.ackOrder[self.ackHead], self.acks[id] = id, ack
end

function Bridge:queue(request, ok, code, message, data, cache, forceStatus)
    request = type(request) == "table" and request or {}
    local id = type(request.id) == "string" and request.id or ""
    local session = type(request.session) == "string" and request.session or self.session
    local ack = Json.encode({
        id = id, session = session, ok = ok, code = code, message = message,
        at = math.floor(self.epoch()), data = data,
    })
    if cache then self:remember(id, ack) end
    self.pending = {ack = ack, forceStatus = forceStatus, request = request, code = code,
        statusDeadline = forceStatus and self.clock() + 2}
end

function Bridge:accept(request, ctx)
    local validId = type(request) == "table" and type(request.id) == "string"
        and #request.id > 0 and #request.id <= 128
    if not validId or type(request.session) ~= "string" then
        self:queue(request, false, "invalid_request", "Invalid command envelope")
        return
    end
    if request.session ~= self.session then
        self:queue(request, false, "session_mismatch", "Command belongs to another session")
        return
    end
    local ack = self.acks[request.id]
    if ack then
        self.pending = {ack = ack, request = request, code = "duplicate"}
        return
    end
    if type(request.cmd) ~= "string" or request.cmd == "" or #request.cmd > 128
        or type(request.issued) ~= "number" then
        self:queue(request, false, "invalid_request", "Invalid command envelope", nil, true)
        return
    end
    local age = self.epoch() - request.issued
    if age > COMMAND_LIFETIME then
        self:queue(request, false, "expired", "Command is older than 10 seconds", nil, true)
        return
    end
    if age < -FUTURE_TOLERANCE then
        self:queue(request, false, "invalid_time", "Command issue time is in the future", nil, true)
        return
    end
    local handler = self.handlers[request.cmd]
    if not handler then
        self:queue(request, false, "unknown_command", "Unknown command", nil, true)
        return
    end
    local args = request.args
    if args == nil then args = {} end
    self:advance(request, false, handler, args, ctx)
end

function Bridge:advance(request, polling, handler, ...)
    local called, ok, code, message, data = xpcall(handler, handlerTrace, ...)
    if not called then
        self.inflight = nil
        self.log:write("command:" .. request.cmd, "Command " .. request.cmd .. ": " .. ok.traceback, ok.message)
        self:queue(request, false, "handler_error", "Command handler failed", nil, true)
        return
    end
    if not polling and type(ok) == "function" then
        self.inflight = {request = request, poll = ok}
        return
    end
    if polling and ok == nil then return end
    self.inflight = nil
    ok = ok == true
    self:queue(request, ok, tostring(code or (ok and "ok" or "failed")), tostring(message or ""),
        data, true, ok and request.cmd == "status_now")
end

function Bridge:write(name, data)
    local ok, reason = self.fs.writeAtomic(self.root .. "/" .. name, data)
    if not ok then self.log:write("write:" .. name, "Cannot write " .. name .. ": " .. tostring(reason)) end
    return ok
end

function Bridge:refreshStatus()
    if not self.statusDirty then return end
    self.encodedStatus = Json.encode(self.status)
    self.statusPending = self.encodedStatus ~= self.publishedStatus
    self.statusDirty = false
end

function Bridge:stagePublication(name, data)
    local ok, reason = self.fs.stageAtomic(self.root .. "/" .. name, data)
    if ok then
        self.publication = {name = name, data = data}
    else
        self.log:write("stage:" .. name, "Cannot stage " .. name .. ": " .. tostring(reason))
    end
    return ok
end

function Bridge:commitPublication(now)
    local publication = self.publication
    local name = publication.name
    self.publication = nil
    local ok, reason = self.fs.commitAtomic(self.root .. "/" .. name)
    if not ok then
        self.log:write("commit:" .. name, "Cannot publish " .. name .. ": " .. tostring(reason))
    end
    if name == HEARTBEAT then
        self.heartbeatAt = now + HEARTBEAT_INTERVAL
        if ok then self.heartbeatSeq = self.heartbeatSeq + 1 end
    elseif ok then
        self.publishedStatus = publication.data
        self.statusPending = self.encodedStatus ~= self.publishedStatus
        if publication.command then publication.command.forceStatus = false end
    else
        self.statusRetryAt = now + STATUS_RETRY_DELAY
    end
end

function Bridge:stageStatus(now)
    if self:stagePublication(STATUS, self.encodedStatus) then
        self.publication.command = self.pending
    else
        self.statusRetryAt = now + STATUS_RETRY_DELAY
    end
end

function Bridge:initialize()
    self.initialized = true
    local prior = self.fs.read(self.root .. "/journal.tsv", 2 * 1024 * 1024)
    for line in (prior or ""):gmatch("[^\r\n]+") do
        self.journal[#self.journal + 1] = line
        if #self.journal > JOURNAL_LIMIT then table.remove(self.journal, 1) end
    end
    local path = self.root .. "/inbox.processing.json"
    if self.fs.exists(path) then
        local request = Json.decode(self.fs.read(path, COMMAND_LIMIT))
        self:queue(request, false, "interrupted", "Previous command may already have run")
    end
end

function Bridge:flushCommand(now, writeSlot)
    local pending = self.pending
    if not pending.ackPublished then
        if pending.forceStatus and now >= pending.statusDeadline then
            self:queue(pending.request, false, "status_unavailable", "The game could not publish its status.", nil, true)
            pending = self.pending
        end
        if pending.forceStatus then
            self:refreshStatus()
            if now >= (self.statusRetryAt or -math.huge) and writeSlot() then self:stageStatus(now) end
            return
        end
        if not writeSlot() then return end
        if not self:write("ack.json", pending.ack) then return end
        pending.ackPublished = true
    end
    local ok, reason = self.fs.remove(self.root .. "/inbox.processing.json")
    if not ok then
        self.log:write("remove:inbox.processing", "Cannot remove processing command: " .. tostring(reason))
        return
    end
    local request = pending.request
    self.journal[#self.journal + 1] = table.concat({
        math.floor(self.epoch()), field(request.id):sub(1, 128), field(request.session):sub(1, 128),
        field(request.cmd):sub(1, 128), field(pending.code):sub(1, 128),
    }, "\t")
    if #self.journal > JOURNAL_LIMIT then table.remove(self.journal, 1) end
    self.journalDirty, self.pending = true, nil
end

-- A whole perf snapshot costs milliseconds on the game thread, so summarize
-- one series per pump. Returns true when this pump summarized one.
function Bridge:stepPerf(now)
    if now < self.perfAt then return false end
    if self.externalPerf then
        self.perfAt, self.perfDraft = now + PERF_INTERVAL, nil
        self.status.perf, self.statusDirty = rounded(self.perfInput, {}), true
        return false
    end
    if not self.perf then return false end
    local draft = self.perfDraft or {index = 0, last10s = {}, last60s = {}}
    draft.index = draft.index + 1
    local name, recent, minute = self.perf:summary(draft.index)
    if name then
        draft.last10s[name], draft.last60s[name] = recent, minute
        self.perfDraft = draft
        return true
    end
    self.perfAt, self.perfDraft = now + PERF_INTERVAL, nil
    self.status.perf = rounded({last10s = draft.last10s, last60s = draft.last60s}, {})
    self.statusDirty = true
    return false
end

local function grant() return true end

function Bridge:pump(ctx, writeSlot)
    writeSlot = writeSlot or grant
    if not self.initialized then self:initialize() end
    local now = self.clock()
    local summarized = self:stepPerf(now)
    if not self.publication and now >= self.heartbeatAt then
        if writeSlot() and not self:stagePublication(HEARTBEAT, string.format("%s %d %d\n",
            self.session, math.floor(self.epoch()), self.heartbeatSeq + 1)) then
            self.heartbeatAt = now + HEARTBEAT_INTERVAL
        end
        return
    end
    if self.inflight and (not self.publication or self.publication.name ~= HEARTBEAT) then
        self:advance(self.inflight.request, true, self.inflight.poll, ctx)
    end
    if self.publication then
        if writeSlot() then self:commitPublication(now) end
        return
    end
    if self.pending then self:flushCommand(now, writeSlot); return end
    local inbox, processing = self.root .. "/inbox.json", self.root .. "/inbox.processing.json"
    if not self.inflight and self.fs.exists(inbox) and self.fs.claim(inbox, processing) then
        local request = Json.decode(self.fs.read(processing, COMMAND_LIMIT))
        self:accept(request, ctx)
        if self.pending then self:flushCommand(now, writeSlot) end
        return
    end
    if self.journalDirty and now >= (self.journalRetryAt or 0) and writeSlot() then
        if self:write("journal.tsv", table.concat(self.journal, "\n") .. "\n") then
            self.journalDirty, self.journalRetryAt = false, nil
        else
            self.journalRetryAt = now + 3
        end
        return
    end
    -- Encoding waits for a pump that did not also summarize perf.
    if summarized then return end
    self:refreshStatus()
    if self.statusPending and now >= (self.statusRetryAt or -math.huge) and writeSlot() then
        self:stageStatus(now)
    end
end

return Bridge
