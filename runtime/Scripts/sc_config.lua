-- defaults(), parse(json), read(runtimeRoot) -> normalized config.
-- companion(config, id) resolves settings from normalized or legacy configs.
-- Invalid files use fresh defaults and expose a diagnostic in config_error.
local Fs = require("sc_fs")
local Json = require("sc_json")
local Roster = require("sc_roster")
local Config = {}

local FILE_LIMIT = 16 * 1024
local STANCES = {assist = true, retaliate = true, passive = true}
local FOLLOW = {near = true, mid = true, far = true}
local TRIBE_MODES = {npc = true, drone = true}
local HOLD_FALLBACKS = {
    keyboard = {"F11", "F12", "F5", "F4", "F3"},
    gamepad = {},
}
local KEY_GROUPS = {"keyboard", "gamepad"}

local function companionDefaults(config, id)
    local definition = Roster.select(id)
    if not definition then return nil end
    local defaults = {
        form = definition.form,
        stance = config.default_stance or "retaliate",
        stanceExplicit = false,
        follow = "mid",
        sprint = config.sprint ~= false,
        regroup = true,
        survival = {regen = true, regen_rate = 2, revive = true, revive_delay = 20},
        scaling = {daily = {damage = 100, taken = 100}, boss = {damage = 120, taken = 70}},
    }
    if id == "scarlet" then defaults.hide_hat = false end
    return defaults
end

function Config.companion(config, id)
    local settings = config.companions and config.companions[id]
    return settings or companionDefaults(config, id)
end

function Config.defaults()
    local result = {
        default_stance = "retaliate",
        -- Off: a new game session starts without companions; map changes keep the squad.
        restore_squad = false,
        -- On: companions and EVE never block each other.
        pass_through = true,
        -- On: Boss squad forms use their vanilla Monster/Boss BehaviorTrees in combat when available
        -- and disable_grabs is explicitly turned off.
        native_ai = true,
        -- On: Boss squad forms use audited grab-free combat trees so synced Boss grabs never freeze enemy Bosses.
        disable_grabs = true,
        -- On: attenuates companion knockback MoveAliases and poise-piercing HitLevels so enemies stay in range and can fight back.
        reduce_impact = true,
        notices = true,
        sprint = true,
        tribe_mode = "npc",
        boss_speed_override = false,
        boss_speed = 500,
        companions = {},
        features = {survival = {regen = true, regen_rate = true, revive = true, revive_delay = true},
            scaling = {daily = true}},
        keys = {
            keyboard = {
                raven = "F6", tachy = "F7", scarlet = "F8", recall_all = "F9", hold_all = "F10",
                summon_all = "None", dismiss_all = "None", cycle_stance = "None",
                toggle_pass_through = "None", summon_last_codex = "None", clear_codex = "None",
            },
            gamepad = {
                modifier = "Gamepad_LeftShoulder",
                raven = "Gamepad_DPad_Left",
                tachy = "Gamepad_DPad_Up",
                scarlet = "Gamepad_DPad_Right",
                recall_all = "Gamepad_DPad_Down",
                hold_all = "None",
                summon_all = "None",
                dismiss_all = "None",
                cycle_stance = "None",
                toggle_pass_through = "None",
                summon_last_codex = "None",
                clear_codex = "None",
            },
        },
    }
    for _, id in ipairs(Roster.order) do result.companions[id] = companionDefaults(result, id) end
    return result
end

local function object(value)
    return type(value) == "table" and value ~= Json.null and getmetatable(value) == nil
end

local function invalid(reason)
    local result = Config.defaults()
    result.config_error = reason
    return result
end

local function applyBindings(bindings, overrides, path)
    if overrides == nil then return true end
    if not object(overrides) then return nil, path .. " must be an object" end
    for action in pairs(bindings) do
        local name = overrides[action]
        if name ~= nil then
            if type(name) ~= "string" or not name:match("^[%a][%w_]*$") then
                return nil, path .. "." .. action .. " must be an Unreal key name"
            end
            if name:lower() == "none" then
                if path == "keys.gamepad" and action == "modifier" then
                    return nil, path .. "." .. action .. " must be an Unreal key name"
                end
                name = "None"
            end
            bindings[action] = name
        end
    end
    return true
end

local function fillLegacyHoldBindings(keys, overrides)
    local used = {}
    local missing = {}
    for _, group in ipairs(KEY_GROUPS) do
        local saved = overrides[group]
        missing[group] = not saved or saved.hold_all == nil
        for action, name in pairs(keys[group]) do
            local lookup = name:lower()
            if lookup ~= "none" and (action ~= "hold_all" or not missing[group]) then used[lookup] = true end
        end
    end
    for _, group in ipairs(KEY_GROUPS) do
        if missing[group] then
            local bindings = keys[group]
            local defaultKey = bindings.hold_all:lower()
            if defaultKey ~= "none" then
                if used[defaultKey] then
                    local assigned = "None"
                    for _, name in ipairs(HOLD_FALLBACKS[group]) do
                        if not used[name:lower()] then
                            assigned = name
                            break
                        end
                    end
                    bindings.hold_all = assigned
                end
                if bindings.hold_all:lower() ~= "none" then
                    used[bindings.hold_all:lower()] = true
                end
            end
        end
    end
end

local function boolean(value)
    return type(value) == "boolean"
end

local function numberInRange(minimum, maximum)
    return function(value)
        return type(value) == "number" and value >= minimum and value <= maximum
    end
end

local function applyOptions(settings, overrides, path, rules)
    if overrides == nil then return true end
    if not object(overrides) then return nil, path .. " must be an object" end
    for _, rule in ipairs(rules) do
        local key, accepts = rule[1], rule[2]
        local value = overrides[key]
        if value ~= nil then
            if not accepts(value) then return nil, path .. "." .. key .. " is invalid" end
            settings[key] = value
        end
    end
    return true
end

local SURVIVAL = {
    {"regen", boolean}, {"regen_rate", numberInRange(1, 10)},
    {"revive", boolean}, {"revive_delay", numberInRange(5, 60)},
}
local SCALING = {{"damage", numberInRange(50, 200)}, {"taken", numberInRange(30, 150)}}
-- RunSpeed and JoggingRunSpeed are native floats and the override must permit movement.
local nativeSpeed = numberInRange(0x1p-149, 0x1.fffffep127)
local BOSS_SPEED = {{"enabled", boolean}, {"speed", nativeSpeed}}

local function applyCompanion(settings, overrides, id, fromDisk)
    if overrides == nil then return true end
    local path = "companions." .. id
    local rules = {
        {"form", function(value) return Roster.select(id, value) ~= nil end},
        {"stance", function(value) return STANCES[value] end},
        {"follow", function(value) return FOLLOW[value] end},
        {"sprint", boolean}, {"regroup", boolean},
    }
    if id == "scarlet" then rules[#rules + 1] = {"hide_hat", boolean} end
    local ok, reason = applyOptions(settings, overrides, path, rules)
    if not ok then return nil, reason end
    settings.stanceExplicit = overrides.stance ~= nil

    local survival = overrides.survival
    if fromDisk and object(survival) then
        local rate = survival.regen_rate
        if type(rate) == "number" and rate > 10 and rate <= 20 then survival.regen_rate = 10 end
    end
    ok, reason = applyOptions(settings.survival, survival, path .. ".survival", SURVIVAL)
    if not ok then return nil, reason end
    if overrides.scaling == nil then return true end
    if not object(overrides.scaling) then return nil, path .. ".scaling must be an object" end
    for _, scene in ipairs({"daily", "boss"}) do
        ok, reason = applyOptions(settings.scaling[scene], overrides.scaling[scene], path .. ".scaling." .. scene, SCALING)
        if not ok then return nil, reason end
    end
    return true
end

local function parse(text, fromDisk)
    if type(text) ~= "string" then return invalid("expected JSON text") end
    -- Accept UTF-8 with the optional BOM written by Windows text editors.
    local overrides, reason = Json.decode(text:gsub("^\239\187\191", ""))
    if reason then return invalid(reason) end
    if not object(overrides) then return invalid("config must be an object") end

    local result = Config.defaults()
    if overrides.default_stance ~= nil then
        if not STANCES[overrides.default_stance] then return invalid("default_stance is invalid") end
        result.default_stance = overrides.default_stance
    end
    for _, option in ipairs({"restore_squad", "pass_through", "native_ai", "disable_grabs", "reduce_impact", "notices", "sprint"}) do
        local value = overrides[option]
        if value ~= nil then
            if type(value) ~= "boolean" then return invalid(option .. " must be a boolean") end
            result[option] = value
        end
    end

    if overrides.tribe_mode ~= nil then
        local mode = overrides.tribe_mode == "attackable" and "npc" or overrides.tribe_mode
        if not TRIBE_MODES[mode] then return invalid("tribe_mode is invalid") end
        result.tribe_mode = mode
    end
    if overrides.boss_speed ~= nil then
        if not nativeSpeed(overrides.boss_speed) then return invalid("boss_speed is invalid") end
        result.boss_speed = overrides.boss_speed
    end
    if overrides.boss_speed_override ~= nil then
        if boolean(overrides.boss_speed_override) then
            result.boss_speed_override = overrides.boss_speed_override
        else
            local speed = {enabled = false, speed = result.boss_speed}
            local ok, errorMessage = applyOptions(speed, overrides.boss_speed_override, "boss_speed_override", BOSS_SPEED)
            if not ok then return invalid(errorMessage) end
            result.boss_speed_override, result.boss_speed = speed.enabled, speed.speed
        end
    end

    local overridesByCompanion = overrides.companions
    if overridesByCompanion ~= nil and not object(overridesByCompanion) then
        return invalid("companions must be an object")
    end
    for _, id in ipairs(Roster.order) do
        local settings = result.companions[id]
        settings.stance, settings.sprint = result.default_stance, result.sprint
        local ok, errorMessage = applyCompanion(settings, overridesByCompanion and overridesByCompanion[id], id, fromDisk)
        if not ok then return invalid(errorMessage) end
    end

    if overrides.keys ~= nil then
        if not object(overrides.keys) then return invalid("keys must be an object") end
        for _, group in ipairs(KEY_GROUPS) do
            local ok, errorMessage = applyBindings(result.keys[group], overrides.keys[group], "keys." .. group)
            if not ok then return invalid(errorMessage) end
        end
        if fromDisk then fillLegacyHoldBindings(result.keys, overrides.keys) end
        local used = {}
        for _, group in ipairs(KEY_GROUPS) do
            for action, name in pairs(result.keys[group]) do
                local lookup = name:lower()
                if lookup ~= "none" then
                    local path = "keys." .. group .. "." .. action
                    if used[lookup] then return invalid(path .. " conflicts with " .. used[lookup]) end
                    used[lookup] = path
                end
            end
        end
    end
    return result
end

function Config.parse(text)
    return parse(text, false)
end

function Config.read(root)
    local path = root .. "/config.json"
    local text, reason = Fs.read(path, FILE_LIMIT)
    if text ~= nil then return parse(text, true) end
    if Fs.exists(path) then return invalid(reason or "config could not be read") end
    return Config.defaults()
end

return Config
