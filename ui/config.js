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
    const src = inputKeys && typeof inputKeys === "object" ? inputKeys : {};
    const keys = {...defaultKeys};
    for (const action of [...Object.keys(defaultKeys), "hold_all"]) {
      if (typeof src[action] === "string" && src[action]) keys[action] = src[action];
    }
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
    const rawSurvival = overrides?.survival && typeof overrides.survival === "object" ? overrides.survival : {};
    const survival = {
      regen: typeof rawSurvival.regen === "boolean" ? rawSurvival.regen : true,
      regen_rate: Number.isInteger(rawSurvival.regen_rate) ? rawSurvival.regen_rate : 2,
      revive: typeof rawSurvival.revive === "boolean" ? rawSurvival.revive : true,
      revive_delay: Number.isInteger(rawSurvival.revive_delay) ? rawSurvival.revive_delay : 20,
    };
    if (survival.regen_rate > 10 && survival.regen_rate <= 20) {
      survival.regen_rate = 10;
    }
    const rawDaily = overrides?.scaling?.daily && typeof overrides.scaling.daily === "object" ? overrides.scaling.daily : {};
    const rawBoss = overrides?.scaling?.boss && typeof overrides.scaling.boss === "object" ? overrides.scaling.boss : {};
    const base = {
      form: typeof overrides.form === "string" ? overrides.form : forms[id],
      stance: typeof overrides.stance === "string" ? overrides.stance : "retaliate",
      follow: typeof overrides.follow === "string" ? overrides.follow : "mid",
      sprint: typeof overrides.sprint === "boolean" ? overrides.sprint : true,
      regroup: typeof overrides.regroup === "boolean" ? overrides.regroup : true,
      survival,
      scaling: {
        daily: {
          damage: Number.isInteger(rawDaily.damage) ? rawDaily.damage : 100,
          taken: Number.isInteger(rawDaily.taken) ? rawDaily.taken : 100,
        },
        boss: {
          damage: Number.isInteger(rawBoss.damage) ? rawBoss.damage : 120,
          taken: Number.isInteger(rawBoss.taken) ? rawBoss.taken : 70,
        },
      },
    };
    if (id === "scarlet") base.hide_hat = typeof overrides.hide_hat === "boolean" ? overrides.hide_hat : false;
    return base;
  }

  function defaults(input = {}) {
    const src = input && typeof input === "object" ? input : {};
    const defaultStance = typeof src.default_stance === "string" ? src.default_stance : "retaliate";
    const defaultSprint = typeof src.sprint === "boolean" ? src.sprint : true;
    return {
      default_stance: defaultStance,
      sprint: defaultSprint,
      restore_squad: typeof src.restore_squad === "boolean" ? src.restore_squad : false,
      pass_through: typeof src.pass_through === "boolean" ? src.pass_through : true,
      native_ai: typeof src.native_ai === "boolean" ? src.native_ai : true,
      disable_grabs: typeof src.disable_grabs === "boolean" ? src.disable_grabs : true,
      reduce_impact: typeof src.reduce_impact === "boolean" ? src.reduce_impact : true,
      notices: typeof src.notices === "boolean" ? src.notices : true,
      tribe_mode: src.tribe_mode === "drone" ? "drone" : "npc",
      keys: {
        keyboard: bindings(keyboard, src.keys?.keyboard, "keyboard"),
        gamepad: bindings(gamepad, src.keys?.gamepad, "gamepad"),
      },
      companions: Object.fromEntries(ids.map(id => [id, companion(id, {
        stance: defaultStance, sprint: defaultSprint, ...src.companions?.[id],
      })])),
    };
  }

  window.SCConfig = {defaults, companion};
})();
