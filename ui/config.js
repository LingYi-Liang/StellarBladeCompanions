/* Shared config defaults and normalization for the squad, hotkeys and preview. */
(() => {
  const ids = ["raven", "tachy", "scarlet"];
  const forms = {raven: "human", tachy: "human", scarlet: "boss"};
  const optionalKeys = {
    summon_all: "None", dismiss_all: "None", cycle_stance: "None",
    toggle_pass_through: "None", summon_last_codex: "None", clear_codex: "None",
  };
  const keyboard = {raven: "F6", tachy: "F7", scarlet: "F8", recall_all: "F9", ...optionalKeys};
  const gamepad = {
    modifier: "Gamepad_LeftShoulder", raven: "Gamepad_DPad_Left", tachy: "Gamepad_DPad_Up",
    scarlet: "Gamepad_DPad_Right", recall_all: "Gamepad_DPad_Down", ...optionalKeys,
  };
  const holdKeys = {
    keyboard: ["F10", "F11", "F12", "F5", "F4", "F3"],
    gamepad: ["Gamepad_FaceButton_Top", "Gamepad_FaceButton_Right", "Gamepad_FaceButton_Left",
      "Gamepad_FaceButton_Bottom", "Gamepad_RightShoulder", "Gamepad_LeftThumbstick", "Gamepad_RightThumbstick"],
  };

  function bindings(defaultKeys, inputKeys, device) {
    const keys = {...defaultKeys, ...inputKeys};
    for (const [action, value] of Object.entries(keys)) {
      if (action !== "modifier" && typeof value === "string" && value.toLowerCase() === "none") keys[action] = "None";
    }
    // An older config may already use the new default for another action.
    if (keys.hold_all === undefined) {
      const used = new Set(Object.values(keys).map(key => String(key).toLowerCase()).filter(key => key !== "none"));
      keys.hold_all = holdKeys[device].find(key => !used.has(key.toLowerCase())) ?? "None";
    }
    return keys;
  }

  function companion(id, overrides = {}) {
    const survival = {regen: true, regen_rate: 2, revive: true, revive_delay: 20, ...overrides.survival};
    if (Number.isInteger(survival.regen_rate) && survival.regen_rate > 10 && survival.regen_rate <= 20) {
      survival.regen_rate = 10;
    }
    const base = {
      form: forms[id], stance: "retaliate", follow: "mid", sprint: true, regroup: true,
      ...overrides,
      survival,
      scaling: {
        daily: {damage: 100, taken: 100, ...overrides.scaling?.daily},
        boss: {damage: 120, taken: 70, ...overrides.scaling?.boss},
      },
    };
    if (id === "scarlet") base.hide_hat = typeof overrides.hide_hat === "boolean" ? overrides.hide_hat : false;
    else delete base.hide_hat;
    return base;
  }

  function defaults(input = {}) {
    return {
      default_stance: "retaliate", sprint: true, restore_squad: false, pass_through: true, native_ai: true, disable_grabs: true,
      ...input,
      native_ai: typeof input.native_ai === "boolean" ? input.native_ai : true,
      disable_grabs: typeof input.disable_grabs === "boolean" ? input.disable_grabs : true,
      notices: typeof input.notices === "boolean" ? input.notices : true,
      tribe_mode: input.tribe_mode === "drone" ? "drone" : "npc",
      keys: {
        keyboard: bindings(keyboard, input.keys?.keyboard, "keyboard"),
        gamepad: bindings(gamepad, input.keys?.gamepad, "gamepad"),
      },
      companions: Object.fromEntries(ids.map(id => [id, companion(id, {
        stance: input.default_stance ?? "retaliate", sprint: input.sprint ?? true, ...input.companions?.[id],
      })])),
    };
  }

  window.SCConfig = {defaults, companion};
})();
