package.path = "runtime/Scripts/?.lua;" .. package.path
local Config = require("sc_config")
local Keys = require("sc_keys")

local function fixture(config)
    local f = {held = {}, keyNames = {}, reads = {}, emitted = {}, broken = {}}
    function f.makeController()
        return {
            valid = true,
            IsValid = function(self) return self.valid end,
            IsInputKeyDown = function(self, key)
                assert(self.valid, "invalid controller read")
                assert(type(key) == "table" and type(key.KeyName) == "table", "expected an FKey containing an FName")
                local name = key.KeyName.name
                f.reads[name] = (f.reads[name] or 0) + 1
                if f.broken[name] then error("native input failure") end
                return f.held[name] == true
            end,
        }
    end
    f.controller = f.makeController()
    f.poll = Keys.new({
        FName = function(text)
            f.keyNames[text] = (f.keyNames[text] or 0) + 1
            return {name = text}
        end,
        RegisterKeyBind = function() error("native keybind registration used") end,
    }, function(command, args)
        f.emitted[#f.emitted + 1] = {command, args}
    end, config or Config.defaults())
    function f.tick(now, playable)
        f.poll:tick(now, f.controller, playable ~= false)
    end
    function f.expect(index, command, id)
        local entry = assert(f.emitted[index], "expected key action at index " .. index)
        assert(entry[1] == command and entry[2].id == id)
    end
    return f
end

do
    local f = fixture()
    f.held.F6 = true
    f.tick(0)
    assert(#f.emitted == 0, "held on startup")
    f.held.F6 = false
    f.tick(0.1)
    f.held.F6 = true
    f.tick(1)
    f.expect(1, "toggle", "raven")
    f.tick(1.1)
    assert(#f.emitted == 1, "hold should not repeat")
    f.held.F6 = false
    f.tick(1.11)
    f.held.F6 = true
    f.tick(1.299)
    assert(#f.emitted == 1, "debounce under 300ms")
    f.held.F6 = false
    f.tick(1.2995)
    f.held.F6 = true
    f.tick(1.3)
    f.expect(2, "toggle", "raven")

    f.held.F7, f.held.F8, f.held.F9, f.held.F10 = true, true, true, true
    f.tick(1.31)
    f.expect(3, "toggle", "tachy")
    f.expect(4, "toggle", "scarlet")
    f.expect(5, "recall_all")
    f.expect(6, "hold")
    assert(f.reads.Gamepad_DPad_Left == nil and f.reads.Gamepad_LeftShoulder == 9)
    for name, count in pairs(f.keyNames) do
        assert(count == 1 and f.reads[name] == 9, "one FName per key and one read per frame")
    end
end

do
    local f = fixture()
    f.tick(0)
    f.held.Gamepad_DPad_Left, f.held.Gamepad_FaceButton_Top = true, true
    f.tick(0.1)
    assert(#f.emitted == 0, "requires LB")
    f.held.Gamepad_LeftShoulder = true
    f.tick(0.2)
    assert(#f.emitted == 0, "LB pressed after held D-pad is not a D-pad edge")
    assert(f.reads.Gamepad_DPad_Left == 1, "D-pad polling starts with LB")
    f.held.Gamepad_DPad_Left, f.held.Gamepad_FaceButton_Top = false, false
    f.tick(0.3)
    f.held.Gamepad_DPad_Left = true
    f.tick(0.4)
    f.expect(1, "toggle", "raven")
    f.held.Gamepad_LeftShoulder = false
    f.tick(0.8)
    f.held.Gamepad_LeftShoulder = true
    f.tick(0.9)
    assert(#f.emitted == 1, "repressing LB with the D-pad held does not repeat")
    f.held.Gamepad_DPad_Up = true
    f.held.Gamepad_DPad_Right = true
    f.held.Gamepad_DPad_Down = true
    f.held.Gamepad_FaceButton_Top = true
    f.tick(1)
    f.expect(2, "toggle", "tachy")
    f.expect(3, "toggle", "scarlet")
    f.expect(4, "recall_all")
    assert(#f.emitted == 4 and f.reads.Gamepad_FaceButton_Top == nil,
        "default controller hold_all stays unbound so LB+Y never conflicts with Beta Skills")
end

do
    local f = fixture()
    f.tick(0)
    local priorReads = f.reads.F6
    f.held.F6 = true
    f.tick(0.1, false)
    assert(#f.emitted == 0 and f.reads.F6 == priorReads, "no polling during non-playable states")
    f.tick(0.2)
    assert(#f.emitted == 0, "held from pause is ignored")
    f.held.F6 = false
    f.tick(0.3)
    f.held.F6 = true
    f.tick(0.4)
    f.expect(1, "toggle", "raven")

    priorReads = f.reads.F6
    f.controller.valid = false
    f.tick(1)
    assert(f.reads.F6 == priorReads, "no interaction with invalid controller")
    f.controller = nil
    f.tick(1.1)
    f.controller = f.makeController()
    f.tick(1.2)
    assert(#f.emitted == 1, "new controller starts with an input sample")
    f.held.F6 = false
    f.tick(1.3)
    f.broken.F6 = true
    f.tick(1.4)
    f.broken.F6 = nil
    f.held.F6, f.held.F7 = true, true
    f.tick(1.5)
    f.expect(2, "toggle", "tachy")
    assert(#f.emitted == 2, "failed input reading does not synthesize a press or suppress other keys")
end

do
    local f = fixture()
    f.tick(0)
    local config = Config.parse([[{"keys":{"keyboard":{"raven":"F11","hold_all":"F12"},"gamepad":{
        "modifier":"Gamepad_RightShoulder","raven":"Gamepad_FaceButton_Top","hold_all":"Gamepad_FaceButton_Bottom"}}}]])
    assert(not config.config_error)
    f.poll:configure(config)
    f.held.F11 = true
    f.tick(0.1)
    assert(#f.emitted == 0, "held newly bound key does not fire")
    f.held.F11, f.held.F6 = false, true
    f.tick(0.2)
    assert(#f.emitted == 0 and f.reads.F6 == 1, "old binding is no longer polled")
    f.held.F11 = true
    f.tick(0.3)
    f.expect(1, "toggle", "raven")
    f.held.Gamepad_LeftShoulder, f.held.Gamepad_FaceButton_Top = true, true
    f.tick(0.4)
    assert(#f.emitted == 1)
    f.held.Gamepad_RightShoulder, f.held.Gamepad_FaceButton_Top = true, false
    f.tick(0.5)
    f.held.Gamepad_FaceButton_Top = true
    f.tick(0.6)
    f.expect(2, "toggle", "raven")
    f.held.F12, f.held.Gamepad_FaceButton_Bottom = true, true
    f.tick(0.7)
    f.expect(3, "hold")
    f.expect(4, "hold")
    assert(f.keyNames.F7 == 1, "unchanged bindings reuse their native FKey")
    assert(f.keyNames.None == nil and f.reads.None == nil, "unbound None actions are never polled")
end

do
    local config = Config.parse([[{"keys":{"keyboard":{
        "raven":"None","summon_all":"G","dismiss_all":"H","cycle_stance":"J",
        "toggle_pass_through":"K","summon_last_codex":"L","clear_codex":"P"
    }}}]])
    assert(not config.config_error)
    local f = fixture(config)
    f.tick(0)
    f.held.G, f.held.H, f.held.J, f.held.K, f.held.L, f.held.P = true, true, true, true, true, true
    f.tick(0.4)
    f.expect(1, "summon_all")
    f.expect(2, "dismiss_all")
    f.expect(3, "cycle_stance")
    f.expect(4, "toggle_pass_through")
    f.expect(5, "summon_last_codex")
    f.expect(6, "clear_codex")
    assert(f.reads.F6 == nil and f.reads.None == nil)
end

do
    -- Controller summon_all bound to LB + LT supports analog trigger state and hysteresis.
    local config = Config.parse([[{"keys":{"gamepad":{
        "modifier":"Gamepad_LeftShoulder","summon_all":"Gamepad_LeftTrigger"
    }}}]])
    assert(not config.config_error)
    local f = fixture(config)
    local analog = 0.0
    f.controller.GetInputAnalogKeyState = function(self, key)
        assert(self.valid and key.KeyName.name == "Gamepad_LeftTriggerAxis")
        return analog
    end
    f.tick(0)
    f.held.Gamepad_LeftShoulder = true
    f.tick(0.1)
    analog = 0.60
    f.tick(0.2)
    f.expect(1, "summon_all")
    analog = 0.45
    f.tick(0.6)
    assert(#f.emitted == 1, "hysteresis above 0.40 keeps trigger held without re-firing")
    analog = 0.20
    f.tick(0.7)
    analog = 0.70
    f.tick(0.8)
    f.expect(2, "summon_all")

    -- Reconfiguring unrelated settings preserves cached analog trigger axis keys (LT / RT).
    local reloaded = Config.parse([[{"notices":false,"keys":{"gamepad":{
        "modifier":"Gamepad_LeftShoulder","summon_all":"Gamepad_LeftTrigger","raven":"Gamepad_RightTrigger"
    }}}]])
    assert(not reloaded.config_error)
    f.poll:configure(reloaded)
    analog = 0.0
    local rightAnalog = 0.0
    f.controller.GetInputAnalogKeyState = function(self, key)
        if key.KeyName.name == "Gamepad_LeftTriggerAxis" then return analog end
        if key.KeyName.name == "Gamepad_RightTriggerAxis" then return rightAnalog end
        return 0.0
    end
    f.tick(0.9)
    analog = 0.75
    rightAnalog = 0.75
    f.tick(1.2)
    f.expect(3, "toggle", "raven")
    f.expect(4, "summon_all")
end

print("sc_keys passed")
