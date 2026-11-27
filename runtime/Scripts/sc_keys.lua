-- Keys.new(env, onCommand, config) prepares game-thread key polling.
-- tick(now, controller, playable) reports input edges as queued command intents.
-- configure(config) replaces bindings and requires a fresh edge after rebinding.
local Keys = {}
Keys.__index = Keys

local DEBOUNCE_SECONDS = 0.3
local ACTIONS = {"raven", "tachy", "scarlet", "recall_all", "hold_all"}
local GROUPS = {"keyboard", "gamepad"}

function Keys.new(env, onCommand, config)
    local self = setmetatable({env = env, onCommand = onCommand, byName = {}}, Keys)
    self:configure(config)
    return self
end

function Keys:configure(config)
    local previous = self.byName
    local byName, bindings = {}, {}
    local function key(name, action)
        local index = name:lower()
        local old = previous[index]
        local entry = {name = name, action = action, fkey = old and old.fkey,
            nextPress = old and old.nextPress or -math.huge}
        byName[index] = entry
        return entry
    end

    self.modifier = key(config.keys.gamepad.modifier)
    for _, group in ipairs(GROUPS) do
        local entries = {}
        for index, action in ipairs(ACTIONS) do
            entries[index] = key(config.keys[group][action], action)
        end
        bindings[group] = entries
    end
    self.byName, self.bindings, self.controller = byName, bindings, nil
end

local function valid(controller)
    return controller:IsValid()
end

local function inputKeyDown(controller, fkey)
    return controller:IsInputKeyDown(fkey)
end

local function readKey(env, controller, entry)
    if not entry.fkey then
        local ok, name = pcall(env.FName, entry.name)
        if not ok or not name then return nil end
        entry.fkey = {KeyName = name}
    end
    local ok, held = pcall(inputKeyDown, controller, entry.fkey)
    if ok and type(held) == "boolean" then return held end
end

local function poll(self, now, controller, entries, continuous)
    for _, entry in ipairs(entries) do
        local held = readKey(self.env, controller, entry)
        local pressed = continuous and held == true and entry.held == false
        entry.held = held
        if pressed and now >= entry.nextPress then
            entry.nextPress = now + DEBOUNCE_SECONDS
            if entry.action == "recall_all" then
                self.onCommand("recall_all", {})
            elseif entry.action == "hold_all" then
                self.onCommand("hold", {})
            else
                self.onCommand("toggle", {id = entry.action})
            end
        end
    end
end

function Keys:tick(now, controller, playable)
    if not playable or not controller then
        self.controller = nil
        return
    end
    local ok, alive = pcall(valid, controller)
    if not ok or alive ~= true then
        self.controller = nil
        return
    end

    local continuous = self.controller == controller
    self.controller = controller
    poll(self, now, controller, self.bindings.keyboard, continuous)
    local wasHeld = self.modifier.held
    self.modifier.held = readKey(self.env, controller, self.modifier)
    -- Sample buttons only while the modifier is held. The first sample
    -- primes edges, so a button held before the modifier cannot fire.
    if self.modifier.held then
        poll(self, now, controller, self.bindings.gamepad, continuous and wasHeld == true)
    end
end

return Keys
