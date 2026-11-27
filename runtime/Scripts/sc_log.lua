-- Log.new{clock?, sink?}; :write(key, message, [signature]) records a change.
-- A nil key bypasses deduplication. :flush() closes an elapsed rate-limit window.
local Log = {}
Log.__index = Log
local MAX_LINES = 120

function Log.new(options)
    options = options or {}
    local clock = options.clock or os.clock
    return setmetatable({
        clock = clock, sink = options.sink or print, started = clock(),
        lines = 0, dropped = 0, last = {},
    }, Log)
end

function Log:flush()
    local now = self.clock()
    if now - self.started < 60 then return end
    if self.dropped > 0 then
        self.sink("[SC] Log lines suppressed: " .. self.dropped .. "\n")
    end
    self.started, self.lines, self.dropped = now, 0, 0
end

function Log:write(key, message, signature)
    self:flush()
    message = tostring(message)
    signature = signature or message
    if key ~= nil and self.last[key] == signature then return false end
    if key ~= nil then self.last[key] = signature end
    if self.lines >= MAX_LINES - 1 then
        self.dropped = self.dropped + 1
        return false
    end
    self.lines = self.lines + 1
    local line = message:gsub("[\r\n]+$", ""):gsub("[\r\n]+", " | ")
    self.sink("[SC] " .. line .. "\n")
    return true
end

return Log
