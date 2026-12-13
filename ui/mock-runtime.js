// Browser preview transport. Mirrors the WebView message interface and v2 runtime snapshots.
(() => {
  "use strict";

  const order = ["raven", "tachy", "scarlet"];
  const forms = {
    raven: [{ form: "human", experimental: false }, { form: "beast", experimental: true }],
    tachy: [{ form: "human", experimental: false }, { form: "infected", experimental: true }],
    scarlet: [{ form: "boss", experimental: false }]
  };
  const roster = [
    { id: "raven", name: { zh: "渡鸦", en: "Raven" }, dlc: false },
    { id: "tachy", name: { zh: "迅驰", en: "Tachy" }, dlc: false },
    { id: "scarlet", name: { zh: "红莲", en: "Scarlet" }, dlc: 3596190 }
  ];
  const scenarios = ["online", "standby", "combat", "offline", "no-dlc", "paused"];
  const commandNames = ["summon", "dismiss", "recall", "summon_all", "dismiss_all",
    "recall_all", "hold", "summon_guest", "dismiss_guest", "set_guest_combat",
    "clear_codex", "summon_last_codex", "cycle_stance", "toggle_pass_through",
    "refresh_appearance", "reload_config", "set_stance", "status_now", "ping"];
  const bus = new EventTarget();
  const active = new Map();
  const mockGuestSlots = ["guest", "guest_2", "guest_3", "guest_4", "guest_5", "guest_6"];
  let mockGuests = [];
  let mockWorldCount = 0;
  const path = "C:\\Games\\StellarBlade";
  const settings = {
    gamePath: path, gameFound: true, ue4ss: true, installed: true, installedVersion: "2.0.0",
    packageVersion: "2.0.0", isBeta: false, localVersions: ["2.3.7", "2.3.6", "2.3.5", "2.3.4", "2.3.3", "2.3.2", "2.3.6-beta-2"],
    rollbackAvailable: false, updateConfigured: true,
    gameRunning: true, language: "zh"
  };
  let config;
  let scenario;
  let previousVersion = "";
  let activeRequest = false;

  function readStorage(key) {
    try { return localStorage.getItem("stellar-mock-" + key); }
    catch { return null; }
  }

  function store(key, value) {
    try { localStorage.setItem("stellar-mock-" + key, value); }
    catch { /* A private preview can keep settings in memory. */ }
  }

  function initialize() {
    if (config) return;
    config = window.SCConfig.defaults();
    try {
      const stored = JSON.parse(readStorage("config"));
      if (stored && typeof stored === "object" && !Array.isArray(stored)) {
        config = window.SCConfig.defaults(stored);
      }
    } catch { /* Use defaults for an obsolete preview value. */ }
    settings.language = readStorage("language") === "en" ? "en" : "zh";
    const initial = new URLSearchParams(location.search).get("mock");
    applyScenario(scenarios.includes(initial) ? initial : "online");
  }

  function companion(id) {
    return {
      id, form: config.companions[id].form, forms: forms[id],
      stance: config.companions[id].stance, distance: id === "tachy" ? 340 : 280,
      hidden: false,
      state: scenario === "combat" ? "fighting" : "following"
    };
  }

  function applyScenario(next) {
    scenario = next;
    active.clear();
    settings.gameRunning = next !== "offline";
    if (next !== "standby" && next !== "offline") active.set("tachy", companion("tachy"));
    if (next === "combat") active.set("raven", companion("raven"));
  }

  function connected() {
    return settings.installed && settings.gameRunning;
  }

  function emit(data) {
    bus.dispatchEvent(new MessageEvent("message", { data: structuredClone({ v: 1, ...data }) }));
  }

  function publish() {
    const online = connected();
    const perf = { pump: { count: 100, avg: 0.41 }, frameGap: { count: 600, avg: 16.6 } };
    emit({
      type: "state", connected: online, settings, config, acrylic: false,
      mock: true, scenario,
      diagnostics: {
        connection: online ? "connected" : "offline",
        runtimePath: settings.gamePath + "\\SB\\Binaries\\Win64\\ue4ss\\Mods\\StellarCompanions\\Runtime"
      },
      status: online ? {
        protocol: 2, build: settings.installedVersion, flavor: "release", session: "0000000000000001",
        world: { state: scenario === "paused" ? "paused" : "playable" },
        companions: order.filter(id => active.has(id)).map(id => active.get(id)),
        guest: mockGuests[0] ?? null,
        guests: mockGuests.length ? mockGuests : null,
        worldSpawns: mockWorldCount > 0 ? {count: mockWorldCount} : null,
        features: {
          companions: roster.map(unit => ({
            ...unit, forms: forms[unit.id],
            state: unit.dlc && scenario === "no-dlc" ? "unavailable" : "available"
          })),
          commands: commandNames, survival: {regen: true, regen_rate: true, revive: true, revive_delay: true},
          scaling: {daily: true},
          tribe_mode: config.tribe_mode, frameMode: "frames"
        },
        perf: { last10s: perf, last60s: perf }
      } : null
    });
  }

  function result(msg, ok, code, data) {
    emit({ type: "result", id: msg.id, ok, code, data });
  }

  function command(cmd, args) {
    if (!connected()) return [false, "offline"];
    if (cmd === "ping") return [true, "pong"];
    if (cmd === "status_now" || cmd === "reload_config") return [true, "ok"];
    if (!commandNames.includes(cmd)) return [false, "unknown_command"];
    if (scenario === "paused") return [false, "not_playable"];

    if (cmd === "summon_guest") {
      if (args.role === "enemy" || args.role === "wild") {
        mockWorldCount = Math.min(12, mockWorldCount + 1);
        return [true, "ok", {row: args.row, role: args.role, count: mockWorldCount}];
      }
      const used = new Set(mockGuests.map(item => item.id));
      let slot = mockGuestSlots.find(id => !used.has(id));
      if (!slot) {
        slot = mockGuests.shift().id;
      }
      mockGuests.push({id: slot, row: args.row, state: "following", distance: 400, canFight: true, fight: true});
      return [true, "ok", {id: slot, row: args.row, role: "ally"}];
    }
    if (cmd === "dismiss_guest") {
      if (!mockGuests.length) return [false, "not_active"];
      if (args.id) {
        const index = mockGuests.findIndex(item => item.id === args.id);
        if (index < 0) return [false, "not_active"];
        mockGuests.splice(index, 1);
      } else if (args.row) {
        const before = mockGuests.length;
        mockGuests = mockGuests.filter(item => item.row !== args.row);
        if (mockGuests.length === before) return [false, "not_active"];
      } else {
        mockGuests.pop();
      }
      return [true, "ok"];
    }
    if (cmd === "set_guest_combat") {
      if (!mockGuests.length) return [false, "not_active"];
      const targets = args.id ? mockGuests.filter(item => item.id === args.id) : mockGuests;
      if (!targets.length) return [false, "not_active"];
      for (const item of targets) item.fight = Boolean(args.fight);
      return [true, "ok", {fight: Boolean(args.fight)}];
    }
    if (cmd === "clear_codex") {
      if (!mockWorldCount && !mockGuests.length) return [false, "not_active"];
      const cleared = mockWorldCount + mockGuests.length;
      mockWorldCount = 0;
      mockGuests = [];
      return [true, "ok", {cleared}];
    }
    if (cmd === "refresh_appearance") {
      if (args.id !== undefined) {
        if (!order.includes(args.id)) return [false, "invalid_id"];
        if (!active.has(args.id)) return [false, "not_active"];
        return [true, "ok", {id: args.id, refreshed: 1}];
      }
      const total = active.size + mockGuests.length;
      if (!total) return [false, "not_active"];
      const results = [...active.keys()].map(id => ({id, ok: true, code: "ok"}));
      return [true, "ok", {refreshed: total, results}];
    }
    if (cmd === "hold") {
      if (args.id !== undefined && !order.includes(args.id)) return [false, "invalid_id"];
      const units = args.id === undefined ? [...active.values()] : [active.get(args.id)].filter(Boolean);
      if (!units.length) return [false, "not_active"];
      const holding = units.some(unit => !unit.holding);
      for (const unit of units) {
        unit.holding = holding;
        unit.state = holding ? "holding" : scenario === "combat" ? "fighting" : "following";
      }
      return [true, "ok", {holding}];
    }

    const batch = cmd.endsWith("_all");
    const action = batch ? cmd.slice(0, -4) : cmd;
    if (!batch && !order.includes(args.id)) return [false, "invalid_id"];
    const results = (batch ? order : [args.id]).map(id => {
      let code = "ok";
      if (action === "summon") {
        if (active.has(id)) code = batch ? "ok" : "already_active";
        else if (id === "scarlet" && scenario === "no-dlc") code = "dlc_unavailable";
        else {
          const unit = companion(id);
          unit.form = args.form ?? unit.form;
          if (!forms[id].some(form => form.form === unit.form)) code = "invalid_form";
          else active.set(id, unit);
        }
      } else if (!active.has(id)) {
        if (!batch) code = "not_active";
      } else if (action === "dismiss") active.delete(id);
      else if (action === "recall") active.get(id).distance = 200;
      else if (action === "set_stance") {
        if (["assist", "retaliate", "passive"].includes(args.stance)) active.get(id).stance = args.stance;
        else code = "invalid_stance";
      }
      return { id, ok: code === "ok" || code === "passive_only", code };
    });
    const outcome = results.find(entry => !entry.ok);
    return batch ? [!outcome, outcome?.code ?? "ok", { results }] : [results[0].ok, results[0].code];
  }

  function operation(msg) {
    if (settings.gameRunning) return [false, "game_running"];
    if (!settings.gameFound) return [false, "game_missing"];
    if (!settings.ue4ss) return [false, "ue4ss_missing"];
    let code;
    switch (msg.type) {
      case "install":
        previousVersion = settings.installedVersion;
        settings.installed = true;
        settings.installedVersion = settings.packageVersion;
        code = "installed";
        break;
      case "update":
        if (settings.installedVersion === "2.0.1") return [true, "up_to_date"];
        previousVersion = settings.installedVersion;
        settings.installedVersion = "2.0.1";
        settings.installed = true;
        code = "updated";
        break;
      case "rollback":
        if (!previousVersion) return [false, "rollback_unavailable"];
        settings.installedVersion = previousVersion;
        previousVersion = "";
        code = "rolled_back";
        break;
      case "uninstall":
        settings.installed = false;
        settings.installedVersion = previousVersion = "";
        active.clear();
        code = "uninstalled";
        break;
    }
    settings.rollbackAvailable = Boolean(previousVersion);
    settings.rollbackVersion = previousVersion || null;
    return [true, code];
  }

  function handle(msg) {
    switch (msg.type) {
      case "ready":
        return [true, "ok"];
      case "command":
        return command(msg.cmd, msg.args ?? {});
      case "saveConfig":
        if (!settings.installed) return [false, "mod_not_installed"];
        config = structuredClone(msg.config);
        store("config", JSON.stringify(config));
        for (const unit of active.values()) {
          unit.stance = config.companions[unit.id].stance;
        }
        return [true, connected() ? "saved" : "saved_offline", { saved: true }];
      case "saveSettings":
        if (msg.language !== "zh" && msg.language !== "en") return [false, "invalid_request"];
        settings.language = msg.language;
        store("language", settings.language);
        return [true, "ok"];
      case "selectGame":
        settings.gamePath = path;
        return [true, "ok"];
      case "setGamePath":
        if (typeof msg.path !== "string" || !msg.path.trim()) return [false, "invalid_game_path"];
        settings.gamePath = msg.path.trim();
        return [true, "ok"];
      case "checkUpdate": {
        const latestEntry = window.SCChangelog?.[0] ?? { version: "2.3.3", date: "2026-11-28T04:40:00+08:00", notes: {} };
        const upToDate = settings.packageVersion === latestEntry.version && settings.installedVersion === latestEntry.version;
        return [true, "ok", {
          currentVersion: settings.packageVersion,
          installedVersion: settings.installedVersion,
          isBeta: Boolean(settings.isBeta),
          latest: upToDate,
          newerThanApp: settings.packageVersion !== latestEntry.version,
          offer: {
            version: latestEntry.version,
            date: latestEntry.date,
            size: 1820000,
            packageKind: "app",
            notes: latestEntry.notes
          },
          localVersions: settings.localVersions
        }];
      }
      case "applyVersion": {
        if (settings.gameRunning) return [false, "game_running"];
        if (!settings.gameFound) return [false, "game_missing"];
        if (!settings.ue4ss) return [false, "ue4ss_missing"];
        if (typeof msg.version !== "string" || !/^\d+\.\d+\.\d+(?:-beta-[1-9]\d*)?$/.test(msg.version)) {
          return [false, "invalid_request"];
        }
        previousVersion = settings.installedVersion;
        settings.packageVersion = msg.version;
        settings.installedVersion = msg.version;
        settings.isBeta = msg.version.includes("-beta-");
        settings.installed = true;
        if (!settings.localVersions.includes(msg.version)) settings.localVersions.unshift(msg.version);
        settings.rollbackAvailable = Boolean(previousVersion);
        settings.rollbackVersion = previousVersion || null;
        return [true, "updated", { version: msg.version, restarted: false }];
      }
      case "install":
      case "uninstall":
      case "update":
      case "rollback":
        return operation(msg);
      default:
        return [false, "invalid_request"];
    }
  }

  window.SCMock = {
    addEventListener: bus.addEventListener.bind(bus),
    removeEventListener: bus.removeEventListener.bind(bus),
    postMessage(msg) {
      if (!msg || msg.v !== 1) return;
      initialize();
      if (msg.type === "command") {
        if (activeRequest) { setTimeout(() => result(msg, false, "busy"), 0); return; }
        activeRequest = true;
      }
      const delay = msg.type === "ready" ? 0 : msg.type === "command" ? 280 : 120;
      setTimeout(() => {
        const [ok, code, data] = handle(msg);
        if (msg.type === "command") activeRequest = false;
        publish();
        result(msg, ok, code, data);
      }, delay);
    },
    setScenario(next) {
      if (!scenarios.includes(next)) return;
      initialize();
      applyScenario(next);
      publish();
    }
  };
})();
