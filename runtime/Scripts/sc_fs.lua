-- read(path, [limit]) -> bytes or nil, error; exists(path) -> boolean.
-- writeAtomic(path, text), remove(path) -> true or nil, error.
-- stageAtomic(path, text) writes and closes path.tmp. commitAtomic(path)
-- publishes it, restoring the prior file if a Windows publish fails.
-- claim(from, to) -> boolean, [error]; never replace a pending destination.
local Fs = {}

function Fs.exists(path)
    local file = io.open(path, "rb")
    if not file then return false end
    file:close()
    return true
end

function Fs.read(path, limit)
    local file, reason = io.open(path, "rb")
    if not file then return nil, reason end
    local text
    text, reason = file:read(limit and limit + 1 or "*a")
    file:close()
    if reason then return nil, reason end
    text = text or ""
    if limit and #text > limit then return nil, "file exceeds " .. limit .. " bytes" end
    return text
end

function Fs.remove(path)
    local ok, reason, code = os.remove(path)
    if ok or code == 2 then return true end
    return nil, reason
end

function Fs.stageAtomic(path, text)
    local temporary = path .. ".tmp"
    local file, reason = io.open(temporary, "wb")
    if not file then return nil, reason end
    local written, writeError = file:write(text)
    local closed, closeError = file:close()
    if not written or not closed then
        os.remove(temporary)
        return nil, writeError or closeError
    end
    return true
end

function Fs.commitAtomic(path)
    local temporary = path .. ".tmp"
    if package.config:sub(1, 1) ~= "\\" then return os.rename(temporary, path) end
    -- Moving the old directory entry out of the way keeps its contents
    -- available for rollback, without rewriting either file.
    local backup = path .. ".bak"
    local hasBackup = Fs.exists(backup)
    if hasBackup and Fs.exists(path) then
        local removed, reason = Fs.remove(backup)
        if not removed then return nil, reason end
        hasBackup = false
    end
    if not hasBackup then
        local saved, saveError, code = os.rename(path, backup)
        if not saved and code ~= 2 then return nil, saveError end
        hasBackup = saved == true
    end
    local renamed, renameError = os.rename(temporary, path)
    if renamed then
        if hasBackup then Fs.remove(backup) end
        return true
    end
    if hasBackup then
        local restored, restoreError = os.rename(backup, path)
        if not restored then
            return nil, tostring(renameError) .. "; rollback failed: " .. tostring(restoreError)
        end
    end
    return nil, renameError
end

function Fs.writeAtomic(path, text)
    local staged, stageError = Fs.stageAtomic(path, text)
    if not staged then return nil, stageError end
    local temporary = path .. ".tmp"
    if package.config:sub(1, 1) == "\\" then
        -- The Windows C runtime rename cannot replace an existing file.
        local removed, removeError = Fs.remove(path)
        if not removed then
            os.remove(temporary)
            return nil, removeError
        end
    end
    local renamed, renameError = os.rename(temporary, path)
    if not renamed then os.remove(temporary) end
    return renamed, renameError
end

function Fs.claim(from, to)
    if Fs.exists(to) then return false, "claim destination exists" end
    local renamed, reason = os.rename(from, to)
    return renamed == true, reason
end

return Fs
