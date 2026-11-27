-- Perf.new{log, clock?}; :pump(ms, seconds, stages), :frameCost(ms, seconds),
-- :frameGap(ms, seconds) record samples. :snapshot() returns last10s and last60s.
-- :summary(index) -> name, last10s, last60s for one series (nil past the last),
-- so a caller can spread a snapshot over several pumps.
-- :report() emits the minute summary when due. All durations are milliseconds.
local Json = require("sc_json")
local Perf = {}
Perf.__index = Perf

local SAMPLE_CAP = 1200
local BUCKETS_PER_SECOND = 10
local BUCKET_CAP = 60 * BUCKETS_PER_SECOND + 1
local SERIES = {"pump", "frameCost", "frameGap"}

local function series(threshold)
    return {threshold = threshold, samples = {}, head = 0, buckets = {}}
end

function Perf.new(options)
    local clock = options.clock or os.clock
    return setmetatable({
        log = options.log, clock = clock, reportAt = clock() + 60, slowLogs = 0,
        pumpSeries = series(4), frameCostSeries = series(0.3), frameGapSeries = series(50),
    }, Perf)
end

local function record(stream, ms, now, stages)
    local head = stream.head % SAMPLE_CAP + 1
    local sample = stream.samples[head] or {}
    sample.at, sample.ms = now, ms
    stream.samples[head], stream.head = sample, head

    -- Retain summary statistics across the full minute even at high frame rates.
    -- A partially overlapping bucket can add up to 100 ms at the older edge.
    local slot = math.floor(now * BUCKETS_PER_SECOND)
    local index = slot % BUCKET_CAP + 1
    local bucket = stream.buckets[index]
    if not bucket or bucket.slot ~= slot then
        bucket = {slot = slot, count = 0, sum = 0, max = 0, slow = 0, stages = {}}
        stream.buckets[index] = bucket
    end
    bucket.lastAt = now
    bucket.count = bucket.count + 1
    bucket.sum = bucket.sum + ms
    bucket.max = math.max(bucket.max, ms)
    if ms >= stream.threshold then bucket.slow = bucket.slow + 1 end

    if stages then
        for name, spent in pairs(stages) do
            local phase = bucket.stages[name] or {sum = 0, max = 0}
            phase.sum = phase.sum + spent
            phase.max = math.max(phase.max, spent)
            bucket.stages[name] = phase
        end
    end
end

function Perf:pump(ms, now, stages)
    record(self.pumpSeries, ms, now, stages)
    if ms < self.pumpSeries.threshold or self.slowLogs >= 60 or not self.log then return end
    self.slowLogs = self.slowLogs + 1
    local parts = {}
    for name, spent in pairs(stages or {}) do
        parts[#parts + 1] = string.format("%s=%.2fms", name, spent)
    end
    table.sort(parts)
    self.log:write(nil, string.format("Slow pump %.2fms %s", ms, table.concat(parts, " ")))
end

function Perf:frameCost(ms, now, stages)
    record(self.frameCostSeries, ms, now, stages)
end

function Perf:frameGap(ms, now)
    record(self.frameGapSeries, ms, now)
end

local function summarize(stream, now, seconds)
    local count, sum, maximum, slow = 0, 0, 0, 0
    local phases = {}
    local cutoff = now - seconds
    local oldestSlot = math.floor(cutoff * BUCKETS_PER_SECOND)
    local newestSlot = math.floor(now * BUCKETS_PER_SECOND)
    for _, bucket in pairs(stream.buckets) do
        if bucket.slot >= oldestSlot and bucket.slot <= newestSlot and bucket.lastAt >= cutoff then
            count = count + bucket.count
            sum = sum + bucket.sum
            maximum = math.max(maximum, bucket.max)
            slow = slow + bucket.slow
            for name, phase in pairs(bucket.stages) do
                local total = phases[name] or {name = name, sum = 0, max = 0}
                total.sum = total.sum + phase.sum
                total.max = math.max(total.max, phase.max)
                phases[name] = total
            end
        end
    end
    -- p95 from value counts: in game, os.clock() yields whole milliseconds, so
    -- sorting the few distinct values is far cheaper than sorting every sample.
    local counts, distinct, samples = {}, {}, 0
    for _, sample in ipairs(stream.samples) do
        if sample.at >= cutoff and sample.at <= now then
            local ms = sample.ms
            local seen = counts[ms]
            if seen then
                counts[ms] = seen + 1
            else
                counts[ms], distinct[#distinct + 1] = 1, ms
            end
            samples = samples + 1
        end
    end
    table.sort(distinct)
    local p95, rank = 0, math.ceil(samples * 0.95)
    for _, ms in ipairs(distinct) do
        rank = rank - counts[ms]
        if rank <= 0 then p95 = ms; break end
    end
    local stages = Json.array()
    for _, phase in pairs(phases) do stages[#stages + 1] = phase end
    table.sort(stages, function(left, right)
        if left.sum == right.sum then return left.name < right.name end
        return left.sum > right.sum
    end)
    for index = #stages, 7, -1 do stages[index] = nil end
    for _, phase in ipairs(stages) do
        phase.avg = phase.sum / count
        phase.share = sum > 0 and phase.sum / sum or 0
    end
    return {
        count = count, avg = count > 0 and sum / count or 0, max = maximum, slow = slow,
        p95 = p95, p95Samples = samples, stages = stages,
    }
end

local function window(self, now, seconds)
    local result = {}
    for _, name in ipairs(SERIES) do
        result[name] = summarize(self[name .. "Series"], now, seconds)
    end
    return result
end

function Perf:snapshot()
    local now = self.clock()
    return {last10s = window(self, now, 10), last60s = window(self, now, 60)}
end

function Perf:summary(index)
    local name = SERIES[index]
    if not name then return nil end
    local stream, now = self[name .. "Series"], self.clock()
    return name, summarize(stream, now, 10), summarize(stream, now, 60)
end

function Perf:report()
    local now = self.clock()
    if now < self.reportAt then return end
    self.reportAt = now + 60
    if not self.log then return end
    local summary, parts = window(self, now, 60), {}
    for _, name in ipairs(SERIES) do
        local data = summary[name]
        parts[#parts + 1] = string.format("%s n=%d avg=%.2f p95=%.2f max=%.2f slow=%d",
            name, data.count, data.avg, data.p95, data.max, data.slow)
    end
    for _, stream in ipairs({summary.pump, summary.frameCost}) do
        for _, stage in ipairs(stream.stages) do
            parts[#parts + 1] = string.format("%s=%.2fms (%.0f%%)", stage.name, stage.avg, stage.share * 100)
        end
    end
    self.log:write(nil, "Perf 60s " .. table.concat(parts, " | "))
end

return Perf
