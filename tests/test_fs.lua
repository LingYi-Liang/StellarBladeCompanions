package.path = "runtime/Scripts/?.lua;" .. package.path
local Fs = require("sc_fs")
local root = assert(os.getenv("SC_TEST_TMP"))
local path, target = root .. "/message", root .. "/claimed"

assert(not Fs.exists(path))
assert(not Fs.read(path))
assert(Fs.writeAtomic(path, "abc\0\n"))
assert(Fs.exists(path) and not Fs.exists(path .. ".tmp"))
assert(Fs.read(path, 5) == "abc\0\n")
assert(Fs.read(path, 4) == nil)
assert(Fs.writeAtomic(path, "replacement"))
assert(Fs.read(path) == "replacement")
assert(Fs.writeAtomic(target, "prior claim"))
assert(not Fs.claim(path, target))
assert(Fs.read(target) == "prior claim" and Fs.read(path) == "replacement")
assert(Fs.remove(target))
assert(Fs.claim(path, target))
assert(not Fs.exists(path) and Fs.read(target) == "replacement")
assert(not Fs.claim(path, target))
assert(Fs.remove(target) and Fs.remove(target))
assert(Fs.writeAtomic(path, ""))
assert(Fs.read(path, 0) == "")
local ok, err = Fs.writeAtomic(root .. "/missing/fail", "content")
assert(not ok and type(err) == "string")

assert(Fs.writeAtomic(path, "prior"))
assert(Fs.stageAtomic(path, "next"))
assert(Fs.read(path) == "prior" and Fs.read(path .. ".tmp") == "next")
assert(Fs.commitAtomic(path))
assert(Fs.read(path) == "next" and not Fs.exists(path .. ".tmp") and not Fs.exists(path .. ".bak"))

local open = io.open
io.open = function(name, mode)
    local file, reason = open(name, mode)
    if name ~= path .. ".tmp" or mode ~= "wb" then return file, reason end
    return {
        write = function(_, text) return file:write(text) end,
        close = function() file:close(); return nil, "close failed" end,
    }
end
ok, err = Fs.stageAtomic(path, "uncommitted")
io.open = open
assert(not ok and err == "close failed")
assert(Fs.read(path) == "next" and not Fs.exists(path .. ".tmp"))

-- Exercise the Windows rollback even when the suite runs on a POSIX host.
assert(Fs.stageAtomic(path, "replacement"))
local rename, config = os.rename, package.config
package.config = "\\" .. config:sub(2)
os.rename = function(from, to)
    if from == path .. ".tmp" then
        assert(to == path and not Fs.exists(path))
        assert(Fs.read(path .. ".bak") == "next")
        return nil, "publish failed", 13
    end
    return rename(from, to)
end
ok, err = Fs.commitAtomic(path)
os.rename = rename
assert(not ok and err == "publish failed")
assert(Fs.read(path) == "next" and Fs.read(path .. ".tmp") == "replacement")
assert(not Fs.exists(path .. ".bak"))
assert(Fs.commitAtomic(path))
package.config = config
assert(Fs.read(path) == "replacement" and not Fs.exists(path .. ".tmp") and not Fs.exists(path .. ".bak"))
