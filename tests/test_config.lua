package.path = "runtime/Scripts/?.lua;" .. package.path
local Config = require("sc_config")
local Fs = require("sc_fs")
local Json = require("sc_json")
local Roster = require("sc_roster")

local root = assert(os.getenv("SC_TEST_TMP")):gsub("\\", "/")
local configPath = root .. "/config.json"
local defaults = Config.defaults()

assert(defaults.default_stance == "retaliate" and defaults.restore_squad == false and defaults.sprint)
assert(defaults.pass_through == true and Config.parse('{"pass_through":false}').pass_through == false)
assert(defaults.disable_grabs == true and Config.parse('{"disable_grabs":false}').disable_grabs == false)
assert(defaults.reduce_impact == true and Config.parse('{"reduce_impact":false}').reduce_impact == false)
assert(Config.parse('{"native_ai":true}').disable_grabs == true, "upgraded configs without disable_grabs default to grab protection on")
assert(defaults.notices == true and Config.parse('{"notices":false}').notices == false)
assert(defaults.tribe_mode == "npc" and not defaults.boss_speed_override and defaults.boss_speed == 500)
assert(defaults.features.survival.revive and defaults.features.survival.revive_delay
    and defaults.features.survival.regen and defaults.features.survival.regen_rate
    and defaults.features.scaling.daily and not defaults.features.scaling.boss)
assert(defaults.companions.tachy.survival.regen and defaults.companions.tachy.survival.regen_rate == 2)
assert(defaults.companions.tachy.survival.revive == true and defaults.companions.tachy.survival.revive_delay == 20)
assert(Config.parse('{"tribe_mode":"npc"}').tribe_mode == "npc")
assert(Config.parse('{"tribe_mode":"drone"}').tribe_mode == "drone")
assert(defaults.companions.tachy.form == "human" and defaults.companions.raven.form == "human")
assert(defaults.companions.scarlet.form == "boss" and defaults.companions.scarlet.regroup)
assert(defaults.companions.scarlet.hide_hat == false and defaults.companions.raven.hide_hat == nil
    and defaults.companions.tachy.hide_hat == nil)
local hatConfig = Config.parse('{"companions":{"scarlet":{"hide_hat":true}}}')
assert(hatConfig.config_error == nil and hatConfig.companions.scarlet.hide_hat == true)
assert(Config.companion(hatConfig, "scarlet").hide_hat == true)
assert(defaults.keys.keyboard.raven == "F6" and defaults.keys.keyboard.tachy == "F7")
assert(defaults.keys.keyboard.scarlet == "F8" and defaults.keys.keyboard.recall_all == "F9")
assert(defaults.keys.gamepad.modifier == "Gamepad_LeftShoulder" and defaults.keys.gamepad.raven == "Gamepad_DPad_Left")
assert(defaults.keys.gamepad.tachy == "Gamepad_DPad_Up" and defaults.keys.gamepad.scarlet == "Gamepad_DPad_Right")
assert(defaults.keys.gamepad.recall_all == "Gamepad_DPad_Down")
assert(defaults.keys.keyboard.hold_all == "F10" and defaults.keys.gamepad.hold_all == "Gamepad_FaceButton_Top")
for _, extra in ipairs({"summon_all", "dismiss_all", "cycle_stance", "toggle_pass_through", "summon_last_codex", "clear_codex"}) do
    assert(defaults.keys.keyboard[extra] == "None" and defaults.keys.gamepad[extra] == "None")
end
local unbound = Config.parse('{"keys":{"keyboard":{"raven":"none","cycle_stance":"G","summon_all":"None"}}}')
assert(unbound.config_error == nil and unbound.keys.keyboard.raven == "None" and unbound.keys.keyboard.cycle_stance == "G")
local badModifier = Config.parse('{"keys":{"gamepad":{"modifier":"None"}}}')
assert(type(badModifier.config_error) == "string")
local encodedDefaults = Json.encode(defaults)
assert(Json.encode(Config.read(root)) == encodedDefaults)
assert(Json.encode(Config.parse("{}")) == encodedDefaults)
defaults.keys.keyboard.raven = "F11"
assert(Config.defaults().keys.keyboard.raven == "F6")
defaults.companions.tachy.scaling.boss.damage = 50
assert(defaults.companions.raven.scaling.boss.damage == 120)
assert(Config.defaults().companions.tachy.scaling.boss.damage == 120)

local override = [[{
    "default_stance": "assist",
    "restore_squad": false,
    "sprint": false,
    "keys": {
        "keyboard": {"raven": "F11", "recall_all": "K"},
        "gamepad": {"modifier": "Gamepad_RightShoulder", "tachy": "Gamepad_FaceButton_Top"}
    },
    "future_field": 1
}]]
assert(Fs.writeAtomic(configPath, "\239\187\191" .. override))
local config = Config.read(root)
assert(config.config_error == nil and config.default_stance == "assist")
assert(config.restore_squad == false and config.sprint == false)
for _, id in ipairs(Roster.order) do
    local settings = Config.companion(config, id)
    assert(settings.stance == "assist" and not settings.stanceExplicit and not settings.sprint)
end
assert(config.keys.keyboard.raven == "F11" and config.keys.keyboard.recall_all == "K")
assert(config.keys.keyboard.tachy == "F7" and config.keys.gamepad.raven == "Gamepad_DPad_Left")
assert(config.keys.gamepad.modifier == "Gamepad_RightShoulder" and config.keys.gamepad.tachy == "Gamepad_FaceButton_Top")
assert(config.keys.keyboard.hold_all == "F10" and config.keys.gamepad.hold_all == "Gamepad_FaceButton_Right")
assert(Config.parse('{"default_stance":"passive"}').default_stance == "passive")

local extended = [[{
    "default_stance": "assist",
    "sprint": false,
    "tribe_mode": "attackable",
    "boss_speed_override": {"enabled":true,"speed":505.5},
    "companions": {
        "tachy": {"form":"infected","stance":"retaliate","follow":"near","sprint":true,"regroup":false,
                  "survival":{"regen":false,"regen_rate":10,"revive":false,"revive_delay":40},
                  "scaling":{"daily":{"damage":130,"taken":80},"boss":{"taken":40}}},
        "raven": {"form":"beast","follow":"far"}
    }
}]]
assert(Fs.writeAtomic(configPath, extended))
config = Config.read(root)
assert(config.config_error == nil and config.tribe_mode == "npc")
assert(config.boss_speed_override and config.boss_speed == 505.5)
local tachy = Config.companion(config, "tachy")
assert(tachy.form == "infected" and tachy.stance == "retaliate" and tachy.stanceExplicit)
assert(tachy.follow == "near" and tachy.sprint and not tachy.regroup)
assert(tachy.survival.regen == false and tachy.survival.regen_rate == 10)
assert(tachy.survival.revive == false and tachy.survival.revive_delay == 40)
assert(tachy.scaling.daily.damage == 130 and tachy.scaling.daily.taken == 80)
assert(tachy.scaling.boss.damage == 120 and tachy.scaling.boss.taken == 40)
assert(config.features.survival.revive and config.features.survival.revive_delay and config.features.scaling.daily)
local raven = Config.companion(config, "raven")
assert(raven.form == "beast" and raven.follow == "far" and raven.stance == "assist" and not raven.sprint and raven.regroup)
assert(Config.companion(config, "scarlet").form == "boss")
assert(Config.companion({default_stance = "passive", sprint = false}, "raven").stance == "passive")
assert(Config.companion({default_stance = "passive", sprint = false}, "raven").sprint == false)
assert(Config.companion({}, "missing") == nil)

local speed = Config.parse('{"boss_speed_override":true,"boss_speed":475}')
assert(speed.boss_speed_override and speed.boss_speed == 475)
assert(Config.parse('{"boss_speed_override":true}').boss_speed == 500)
assert(Fs.read(configPath, 16 * 1024) == extended)

local legacy = [[{"keys":{"keyboard":{"raven":"F10","tachy":"F11"}},
    "companions":{"raven":{"survival":{"regen_rate":20,"revive_delay":40}}}}]]
assert(Fs.writeAtomic(configPath, legacy))
config = Config.read(root)
assert(config.config_error == nil and config.keys.keyboard.raven == "F10" and config.keys.keyboard.hold_all == "F12")
assert(config.companions.raven.survival.regen_rate == 10 and config.companions.raven.survival.revive_delay == 40)
assert(Fs.read(configPath, 16 * 1024) == legacy)
assert(Config.parse('{"companions":{"tachy":{"survival":{"regen_rate":1}}}}').companions.tachy.survival.regen_rate == 1)
local remapped = Config.parse('{"keys":{"keyboard":{"hold_all":"K"},"gamepad":{"hold_all":"Gamepad_FaceButton_Left"}}}')
assert(remapped.keys.keyboard.hold_all == "K" and remapped.keys.gamepad.hold_all == "Gamepad_FaceButton_Left")

local function assertDefaultsOnError(config)
    assert(type(config.config_error) == "string" and #config.config_error > 0)
    config.config_error = nil
    assert(Json.encode(config) == encodedDefaults)
end

for _, input in ipairs({
    "", "{", "null", "[]", "true", "42", '"foo"', '{"default_stance":"attack"}',
    '{"restore_squad":0}', '{"reduce_impact":"false"}', '{"reduce_impact":1}', '{"notices":"true"}', '{"notices":null}', '{"sprint":"false"}', '{"sprint":null}', '{"keys":[]}',
    '{"keys":{"keyboard":null}}', '{"keys":{"gamepad":false}}', '{"keys":{"keyboard":{"raven":17}}}',
    '{"keys":{"keyboard":{"raven":"F 5"}}}', '{"keys":{"keyboard":{"raven":"f7"}}}',
    '{"keys":{"gamepad":{"modifier":"Gamepad_DPad_Right"}}}',
    '{"keys":{"keyboard":{"hold_all":"f6"}}}',
    '{"keys":{"gamepad":{"hold_all":"Gamepad_LeftShoulder"}}}',
    '{"keys":{"keyboard":{"raven":"F11"},"gamepad":{"scarlet":"f11"}}}',
    '{"default_stance":"assist","restore_squad":false,"keys":{"keyboard":{"recall_all":null}}}',
    '{"tribe_mode":"monster"}', '{"boss_speed_override":null}', '{"boss_speed_override":{"enabled":1}}',
    '{"boss_speed":0}', '{"boss_speed":1e50}', '{"boss_speed":1e-50}',
    '{"companions":[]}', '{"companions":{"tachy":null}}',
    '{"companions":{"tachy":{"form":"beast"}}}', '{"companions":{"raven":{"stance":"charge"}}}',
    '{"companions":{"raven":{"follow":260}}}', '{"companions":{"raven":{"sprint":0}}}',
    '{"companions":{"scarlet":{"regroup":"true"}}}',
    '{"companions":{"scarlet":{"hide_hat":"true"}}}', '{"companions":{"scarlet":{"hide_hat":1}}}',
    '{"companions":{"tachy":{"survival":[]}}}',
    '{"companions":{"tachy":{"survival":{"regen_rate":10.5}}}}',
    '{"companions":{"tachy":{"survival":{"regen_rate":0}}}}',
    '{"companions":{"tachy":{"survival":{"revive_delay":0}}}}',
    '{"companions":{"tachy":{"scaling":{"daily":{"damage":201}}}}}',
    '{"companions":{"tachy":{"scaling":{"boss":{"taken":29}}}}}',
}) do
    assertDefaultsOnError(Config.parse(input))
end
assertDefaultsOnError(Config.parse(nil))
assert(Fs.writeAtomic(configPath, '{"keys":{"keyboard":{"raven":"F10","hold_all":"F10"}}}'))
assertDefaultsOnError(Config.read(root))
assert(Fs.writeAtomic(configPath, "{"))
assertDefaultsOnError(Config.read(root))
assert(Fs.writeAtomic(configPath, (" "):rep(16 * 1024 + 1)))
local oversized = Config.read(root)
assert(oversized.config_error:find("exceeds", 1, true))
assertDefaultsOnError(oversized)
assert(Fs.writeAtomic(configPath, override))
assert(Config.read(root).keys.keyboard.raven == "F11")
assert(Fs.remove(configPath))
assert(Json.encode(Config.read(root)) == encodedDefaults)
print("sc_config passed")
