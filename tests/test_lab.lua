package.path = "runtime/Scripts/?.lua;" .. package.path

local Lab = require("sc_lab")
local json = require("sc_json")
local root = "offline/Runtime/dev/lab"
local jobPath = root .. "/job.lua"
local runningPath = root .. "/running.lua"

local function fixture()
    local test = {clock = 0, files = {}, steps = {}, logs = {}, writes = 0, claims = 0}
    local filesystem = {}
    function filesystem.exists(path) return test.files[path] ~= nil end
    function filesystem.read(path)
        if test.failRead then return nil, "read failed" end
        return test.files[path]
    end
    function filesystem.claim(source, target)
        test.claims = test.claims + 1
        if not test.files[source] or test.files[target] then return false end
        test.files[target], test.files[source] = test.files[source], nil
        return true
    end
    function filesystem.writeAtomic(path, text)
        test.writes = test.writes + 1
        if test.failWrite then return nil, "write failed" end
        test.files[path] = text
        return true
    end
    function filesystem.remove(path)
        if test.failRemove then return nil, "remove failed" end
        test.files[path] = nil
        return true
    end

    local loop = {}
    function loop:frame(fn, opts)
        assert(opts.name == "lab")
        local step = {fn = fn, active = true}
        test.steps[#test.steps + 1] = step
        return function() step.active = false end
    end

    test.lab = Lab.new({
        root = root,
        world = {get = function() return {map = "F02"} end},
        perf = {testMetric = 7}, bridge = {testSession = "fixture"},
        log = {write = function(_, key) test.logs[#test.logs + 1] = key end},
        loop = loop, fs = filesystem,
        clock = function() return test.clock end,
        epoch = function() return 1000 + math.floor(test.clock) end,
    })

    function test:tick(deltaMs)
        self.clock = self.clock + deltaMs / 1000
        for i = 1, #self.steps do
            local step = self.steps[i]
            if step.active and step.fn() == true then step.active = false end
        end
    end

    function test:active()
        local n = 0
        for _, step in ipairs(self.steps) do
            if step.active then n = n + 1 end
        end
        return n
    end

    function test:job(id, source)
        self.files[jobPath] = "--@id " .. id .. "\r\n" .. source
    end

    function test:result(id)
        return assert(json.decode(assert(self.files[root .. "/result-" .. id .. ".json"])))
    end

    return test
end

do
    local test = fixture()
    test.lab:pump()
    assert(test.claims == 0 and test.writes == 0)
    _G.scTestAdvance = function(ms) test.clock = test.clock + ms / 1000 end
    test:job("quick", [[
        assert(ctx.map == "F02" and sc.perf.testMetric == 7 and sc.bridge.testSession == "fixture")
        assert(kit.str(true) == "true")
        out("hello", nil, false)
        local result = {state = "captured", stream = io.stdout}
        value(result)
        result.state = "mutated"
        scTestAdvance(5)
    ]])
    test.lab:pump()
    _G.scTestAdvance = nil
    local result = test:result("quick")
    assert(result.id == "quick" and result.ok and result.error == json.null and result.traceback == json.null)
    assert(result.started == 1000 and result.finished == 1000)
    assert(result.syncMs == 5 and result.totalMs == 5 and result.maxStepMs == 5)
    assert(result.lines[1] == "hello\tnil\tfalse" and #result.lines == 1)
    assert(result.value.state == "captured" and type(result.value.stream) == "string")
    assert(not test.files[runningPath] and not test.files[jobPath] and test.writes == 1)
    test:job("quick", "error('duplicate ran')")
    test.lab:pump()
    assert(test:result("quick").ok and test.writes == 1 and not test.files[runningPath])
end

do
    local test = fixture()
    _G.scTestAdvance = function(ms) test.clock = test.clock + ms / 1000 end
    test:job("async", [[
        keep()
        local passes = 0
        local cancel = every(1, function() error("cancelled timer ran") end)
        cancel()
        frame(function(elapsed)
            assert(elapsed > 0)
            out("frame")
            return true
        end)
        every(20, function()
            out("every")
            passes = passes + 1
            return passes == 2
        end)
        after(15, function()
            out("after")
            frame(function()
                out("nested")
                scTestAdvance(1)
                return true
            end)
        end)
        after(55, function()
            out("finished")
            done()
        end)
        every(500, function() error("unfinished timer ran") end)
    ]])
    test.lab:pump()
    assert(test:active() == 5 and test.writes == 0)
    local encode = json.encode
    local encodes = 0
    json.encode = function(value)
        encodes = encodes + 1
        return encode(value)
    end
    test:tick(16)
    assert(test:active() == 4 and test.writes == 0)
    test:tick(10)
    test:tick(25)
    test:tick(9)
    assert(test:active() == 0 and test.lab:hasPendingWrite() and test.writes == 0 and encodes == 0)
    test.lab:pump(function() return false end)
    assert(test.files[runningPath] and test.writes == 0 and test.lab:hasPendingWrite() and encodes == 0)
    test.lab:pump(function() return true end)
    json.encode = encode
    assert(encodes == 1)
    local result = test:result("async")
    assert(result.ok and table.concat(result.lines, ",") == "frame,after,every,nested,every,finished")
    assert(math.abs(result.maxStepMs - 1) < 1e-6 and result.syncMs == 0)
    assert(math.abs(result.totalMs - 61) < 1e-6 and not test.lab:hasPendingWrite())
    _G.scTestAdvance = nil
end

do
    local test = fixture()
    test:job("done", [[
        keep()
        after(0, function() error("unexpected callback") end)
        done()
    ]])
    test.lab:pump()
    assert(test:result("done").ok and test:active() == 0)
    test:job("no-keep", [[
        frame(function() error("unexpected callback") end)
    ]])
    test.lab:pump()
    assert(test:result("no-keep").ok and test:active() == 0)
    test:job("external-done", "keep(); _G.scTestDone = done")
    test.lab:pump()
    _G.scTestDone()
    _G.scTestDone = nil
    test.lab:pump()
    assert(test:result("external-done").ok and test:active() == 0)
end

do
    local test = fixture()
    test:job("late", [[
        keep(20)
        every(10, function() error("ran after the deadline") end)
    ]])
    test.lab:pump()
    test:tick(21)
    assert(test:active() == 0)
    test.lab:pump()
    assert(test:result("late").error == "lab job timed out")

    test:job("capped", "keep(999999)")
    test.lab:pump()
    test:tick(119999)
    test.lab:pump()
    assert(test.files[runningPath])
    test:tick(2)
    test.lab:pump()
    assert(test:result("capped").error == "lab job timed out")

    test:job("default", "keep()")
    test.lab:pump()
    test:tick(29999)
    test.lab:pump()
    assert(test.files[runningPath])
    test:tick(2)
    test.lab:pump()
    assert(test:result("default").error == "lab job timed out")
end

do
    local test = fixture()
    test:job("sync-error", "error('sync failure')")
    test.lab:pump()
    local sync = test:result("sync-error")
    assert(not sync.ok and sync.error:find("sync failure", 1, true))
    assert(sync.traceback:find("lab-sync-error", 1, true))

    test:job("syntax-error", "local x =")
    test.lab:pump()
    local syntax = test:result("syntax-error")
    assert(not syntax.ok and syntax.traceback:find("lab-syntax-error", 1, true))

    test:job("step-error", [[
        keep()
        frame(function() error("step failure") end)
        after(100, function() error("cancelled callback ran") end)
    ]])
    test.lab:pump()
    test:tick(16)
    assert(test:active() == 0)
    test.lab:pump()
    local step = test:result("step-error")
    assert(not step.ok and step.error:find("step failure", 1, true))
    assert(step.traceback:find("lab-step-error", 1, true))
end

do
    local test = fixture()
    test:job("lines", "for i = 1, 5000 do out(i) end")
    test.lab:pump()
    local lines = test:result("lines").lines
    assert(#lines == 4000 and lines[4000] == "4000")
    test:job("bytes", [[
        out(string.rep("x", 1024 * 1024))
        out(string.rep("a", 1024 * 1024 - 1))
        out("discarded")
    ]])
    test.lab:pump()
    lines = test:result("bytes").lines
    assert(#lines == 1 and #lines[1] == 1024 * 1024 - 1 and lines[1]:sub(1, 1) == "a")
end

do
    local test = fixture()
    test.files[runningPath] = "--@id old\nerror('interrupted script ran')"
    test:job("next", "value(false)")
    test.lab:pump()
    assert(test:result("old").error == "lab job interrupted by runtime reload")
    assert(test.files[jobPath] and not test.files[runningPath])
    test.lab:pump()
    assert(test:result("next").value == false)
    test.files[jobPath] = "--@id ../escape\nerror('malformed job ran')"
    test.lab:pump()
    assert(test.logs[#test.logs] == "lab-id" and not test.files[runningPath])
end

do
    local test = fixture()
    test:job("retry", "out('once')")
    test.failRead = true
    test.lab:pump()
    assert(test.files[runningPath] and test.logs[#test.logs] == "lab-read")
    test.failRead = false
    test.failWrite = true
    test.lab:pump()
    assert(test.files[runningPath] and test.logs[#test.logs] == "lab-result" and test.lab:hasPendingWrite())
    test.failWrite = false
    test.failRemove = true
    test.lab:pump()
    assert(test.files[runningPath] and test.logs[#test.logs] == "lab-cleanup" and not test.lab:hasPendingWrite())
    test.failRemove = false
    test.lab:pump()
    assert(not test.files[runningPath] and test.writes == 2)
    assert(#test:result("retry").lines == 1 and test:result("retry").lines[1] == "once")
end

print("sc_lab ok")
