-- StellarCompanions dev bootstrap: a minimal lab channel, nothing else.
-- It lets the lead run experiment scripts on the game thread and swap in the real
-- runtime later without a hot-reload key press. Development builds only.
--
-- Job protocol (Runtime/dev/lab/):
--   job.lua      written atomically by the client; first line "--@id <id>"
--   running.lua  the claimed job while it runs
--   result-<id>.json  {id, ok, error, traceback, lines, value, syncMs, totalMs}
--
-- Job environment (falls back to _G):
--   out(...)        append a line
--   value(v)        set the result value
--   keep(ms)        keep the job open after the chunk returns (default 30000, max 120000)
--   done()          finish a kept job
--   every(ms, fn)   game-thread loop; fn(elapsedMs) returning true stops it
--   frame(fn)       per-frame loop with the same contract
--   after(ms, fn)   one-shot
--   kit             reflection helpers (see below)
--   MOD, RT         mod and Runtime folders
local source = debug.getinfo(1, "S").source
local scriptPath = source:sub(1, 1) == "@" and source:sub(2):gsub("\\", "/") or ""
local MOD = scriptPath:match("^(.*)/Scripts/[^/]+$") or "."
local RT = MOD .. "/Runtime"
local LAB = RT .. "/dev/lab"

__SC_BOOT = __SC_BOOT or {}
local B = __SC_BOOT
if B.handle then pcall(CancelDelayedAction, B.handle); B.handle = nil end
if B.job and B.job.cancels then for _, c in ipairs(B.job.cancels) do pcall(c) end end
B.job = nil

local function readAll(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read("a")
    f:close()
    return s
end

local function writeAtomic(path, text)
    local tmp = path .. ".tmp"
    local f, why = io.open(tmp, "wb")
    if not f then return nil, why end
    f:write(text)
    f:close()
    if os.rename(tmp, path) then return true end
    os.remove(path)
    return os.rename(tmp, path)
end

local escapes = { ['"'] = '\\"', ['\\'] = '\\\\', ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t' }
local function esc(s)
    return (s:gsub('[%c"\\]', function(c) return escapes[c] or string.format("\\u%04x", c:byte()) end))
end

local function encode(v, depth)
    depth = depth or 0
    local t = type(v)
    if t == "nil" then return "null" end
    if t == "boolean" then return tostring(v) end
    if t == "number" then
        if v ~= v or v == math.huge or v == -math.huge then return "null" end
        if math.type(v) == "integer" then return tostring(v) end
        return string.format("%.6g", v)
    end
    if t == "string" then return '"' .. esc(v) .. '"' end
    if t == "table" and depth < 10 then
        local n = #v
        if n > 0 or next(v) == nil then
            local parts = {}
            for i = 1, n do parts[i] = encode(v[i], depth + 1) end
            return "[" .. table.concat(parts, ",") .. "]"
        end
        local keys = {}
        for k in pairs(v) do keys[#keys + 1] = k end
        table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
        local parts = {}
        for _, k in ipairs(keys) do parts[#parts + 1] = '"' .. esc(tostring(k)) .. '":' .. encode(v[k], depth + 1) end
        return "{" .. table.concat(parts, ",") .. "}"
    end
    return '"' .. esc(tostring(v)) .. '"'
end

-- ---------------------------------------------------------------- kit
local kit = {}
local function try(fn, ...)
    local ok, a, b, c = pcall(fn, ...)
    if ok then return a, b, c end
end
kit.try = try
function kit.valid(o)
    if o == nil then return false end
    return try(function() return o:IsValid() end) == true
end
function kit.addr(o) if kit.valid(o) then return try(function() return o:GetAddress() end) end end
function kit.name(o) if kit.valid(o) then return try(function() return o:GetFName():ToString() end) end end
function kit.full(o) if kit.valid(o) then return try(function() return o:GetFullName() end) end end
function kit.find(path)
    local o = try(StaticFindObject, path)
    if kit.valid(o) then return o end
end
function kit.class(o) if kit.valid(o) then local c = try(function() return o:GetClass() end); if kit.valid(c) then return c end end end
function kit.super(c) local s = try(function() return c:GetSuperStruct() end); if kit.valid(s) then return s end end
function kit.chain(o)
    local names, c = {}, kit.class(o)
    while c and #names < 32 do names[#names + 1] = kit.name(c) or "?"; c = kit.super(c) end
    return names
end

function kit.str(v, depth)
    depth = depth or 0
    local t = type(v)
    if t ~= "userdata" and t ~= "table" then return tostring(v) end
    if t == "table" then
        if depth > 1 then return "{...}" end
        local parts = {}
        for k, x in pairs(v) do
            parts[#parts + 1] = tostring(k) .. "=" .. kit.str(x, depth + 1)
            if #parts >= 12 then parts[#parts + 1] = "..."; break end
        end
        return "{" .. table.concat(parts, ", ") .. "}"
    end
    -- UObject
    local full = try(function() if v:IsValid() then return v:GetFullName() end end)
    if full then return full end
    local isObj = try(function() return v.IsValid ~= nil end)
    if isObj and try(function() return v:IsValid() end) == false then return "<invalid object>" end
    -- FName / FString / FText
    local s = try(function() return v:ToString() end)
    if type(s) == "string" then return s end
    -- TArray
    local n = try(function() return v:GetArrayNum() end)
    if type(n) == "number" then
        if depth > 1 then return "[" .. n .. " items]" end
        local items = {}
        for i = 1, math.min(n, 8) do items[#items + 1] = kit.str(try(function() return v[i] end), depth + 1) end
        return "[" .. n .. "] " .. table.concat(items, ", ") .. (n > 8 and ", ..." or "")
    end
    return tostring(v)
end

local function eachProperty(cls, fn)
    try(function() cls:ForEachProperty(fn) end)
end

-- props(obj, pattern): {name, type, value} for every property up the class chain.
function kit.props(o, pattern, maxDepthClasses)
    local result, seen, c, depth = {}, {}, kit.class(o), 0
    pattern = pattern and pattern:lower()
    while c and depth < (maxDepthClasses or 32) do
        local owner = kit.name(c)
        eachProperty(c, function(p)
            local n = try(function() return p:GetFName():ToString() end)
            if n and not seen[n] and (not pattern or n:lower():find(pattern)) then
                seen[n] = true
                local kind = try(function() return p:GetClass():GetFName():ToString() end) or "?"
                local value = try(function() return o[n] end)
                result[#result + 1] = { name = n, type = kind, owner = owner, value = kit.str(value) }
            end
        end)
        c = kit.super(c); depth = depth + 1
    end
    return result
end

-- funcs(classOrObject, pattern): function signatures up the class chain.
function kit.funcs(target, pattern)
    local c = target
    if kit.valid(target) and not try(function() return target:IsA(kit.find("/Script/CoreUObject.Class")) end) then c = kit.class(target) end
    local result, seen, depth = {}, {}, 0
    pattern = pattern and pattern:lower()
    while c and depth < 32 do
        local owner = kit.name(c)
        try(function()
            c:ForEachFunction(function(f)
                local n = try(function() return f:GetFName():ToString() end)
                if n and not seen[n] and (not pattern or n:lower():find(pattern)) then
                    seen[n] = true
                    local params = {}
                    eachProperty(f, function(p)
                        local pn = try(function() return p:GetFName():ToString() end) or "?"
                        local pk = try(function() return p:GetClass():GetFName():ToString() end) or "?"
                        params[#params + 1] = pn .. ":" .. pk:gsub("Property$", "")
                    end)
                    result[#result + 1] = owner .. "." .. n .. "(" .. table.concat(params, ", ") .. ")"
                end
            end)
        end)
        c = kit.super(c); depth = depth + 1
    end
    return result
end

-- arr(tarray): Lua list of elements.
function kit.arr(a)
    local list = {}
    local n = try(function() return a:GetArrayNum() end)
    if type(n) == "number" then
        for i = 1, n do list[i] = try(function() return a[i] end) end
        return list
    end
    try(function() a:ForEach(function(_, e) list[#list + 1] = e:get() end) end)
    return list
end

-- Cached player context; resolved with one scan at most every 2 s.
local cache = { at = -10 }
function kit.player()
    if kit.valid(cache.pawn) and kit.valid(cache.pc) then return cache.pc, cache.pawn end
    if os.clock() - cache.at < 2 then return nil end
    cache.at = os.clock()
    local pc = try(FindFirstOf, "SBPlayerController")
    if not kit.valid(pc) then return nil end
    local pawn = try(function() return pc:K2_GetPawn() end)
    if not kit.valid(pawn) then return pc end
    cache.pc, cache.pawn = pc, pawn
    return pc, pawn
end

-- ---------------------------------------------------------------- jobs
local frameLoop = type(LoopInGameThreadAfterFrames) == "function"

local function finish(job, ok, err, tb)
    if job.finished then return end
    job.finished = true
    for _, cancel in ipairs(job.cancels) do pcall(cancel) end
    local result = {
        id = job.id, ok = ok, error = err, traceback = tb, lines = job.lines, value = job.value,
        syncMs = job.syncMs, totalMs = (os.clock() - job.t0) * 1000, maxStepMs = job.maxStep,
        frameLoop = frameLoop,
    }
    local text = encode(result)
    local saved, why = writeAtomic(LAB .. "/result-" .. job.id .. ".json", text)
    if not saved then print("[SC-boot] result write failed: " .. tostring(why) .. "\n") end
    os.remove(LAB .. "/running.lua")
    if B.job == job then B.job = nil end
end

local function step(job, fn, ...)
    if job.finished then return true end
    local t = os.clock()
    local ok, res = xpcall(fn, debug.traceback, ...)
    local ms = (os.clock() - t) * 1000
    if ms > job.maxStep then job.maxStep = ms end
    if not ok then finish(job, false, tostring(res):match("^[^\n]*"), tostring(res)); return true end
    return res == true
end

local function schedule(job, kind, ms, fn)
    local start = os.clock()
    local handle
    local stopped = false
    local function cb()
        if stopped then return end
        if job.finished or step(job, fn, (os.clock() - start) * 1000) then
            stopped = true
            if handle then pcall(CancelDelayedAction, handle) end
        end
    end
    if kind == "frame" and frameLoop then
        handle = LoopInGameThreadAfterFrames(1, cb)
    elseif kind == "after" then
        handle = ExecuteInGameThreadWithDelay and ExecuteInGameThreadWithDelay(ms, cb) or LoopInGameThreadWithDelay(ms, function() cb(); stopped = true; pcall(CancelDelayedAction, handle) end)
    else
        handle = LoopInGameThreadWithDelay(math.max(kind == "frame" and 16 or ms, 1), cb)
    end
    job.cancels[#job.cancels + 1] = function() stopped = true; if handle then pcall(CancelDelayedAction, handle) end end
end

local function runJob(source)
    local id = source:match("^%-%-@id ([%w%-_]+)") or ("job" .. tostring(os.time()))
    local job = { id = id, lines = {}, cancels = {}, t0 = os.clock(), maxStep = 0, keepUntil = nil }
    B.job = job
    local bytes = 0
    local env = setmetatable({
        MOD = MOD, RT = RT, kit = kit, encode = encode,
        out = function(...)
            if #job.lines >= 4000 or bytes > 1048576 then return end
            local parts = {}
            for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
            local line = table.concat(parts, "\t")
            bytes = bytes + #line
            job.lines[#job.lines + 1] = line
        end,
        value = function(v) job.value = v end,
        keep = function(ms) job.keepUntil = os.clock() + math.min(ms or 30000, 120000) / 1000 end,
        done = function() finish(job, true) end,
        every = function(ms, fn) schedule(job, "every", ms, fn) end,
        frame = function(fn) schedule(job, "frame", 0, fn) end,
        after = function(ms, fn) schedule(job, "after", ms, fn) end,
    }, { __index = _G })
    local chunk, why = load(source, "=lab-" .. id, "t", env)
    if not chunk then finish(job, false, "compile: " .. tostring(why)); return end
    local t = os.clock()
    local ok, err = xpcall(chunk, debug.traceback)
    job.syncMs = (os.clock() - t) * 1000
    if not ok then finish(job, false, tostring(err):match("^[^\n]*"), tostring(err)); return end
    if not job.keepUntil then finish(job, true) end
end

local function tick()
    local job = B.job
    if job then
        if job.keepUntil and os.clock() > job.keepUntil then finish(job, false, "timeout") end
        return
    end
    if not os.rename(LAB .. "/job.lua", LAB .. "/running.lua") then return end
    local text = readAll(LAB .. "/running.lua")
    if not text then os.remove(LAB .. "/running.lua"); return end
    runJob(text)
end

B.handle = LoopInGameThreadWithDelay(200, function()
    local ok, err = pcall(tick)
    if not ok and B.lastError ~= tostring(err) then
        B.lastError = tostring(err)
        print("[SC-boot] " .. tostring(err) .. "\n")
    end
end)
B.MOD, B.RT, B.kit, B.encode = MOD, RT, kit, encode
print(("[SC-boot] lab ready at %s (frame loop: %s)\n"):format(LAB, tostring(frameLoop)))
