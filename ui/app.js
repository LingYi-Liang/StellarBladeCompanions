/* Hosts the v1 WebView messages, app state, navigation and localized receipts. */
(() => {
  const version = 1;
  const messages = {
    ok: ["已完成。", "Done."],
    offline: ["游戏未连接。", "The game is offline."],
    not_playable: ["回到游戏操作界面后再试。", "Return to gameplay and try again."],
    not_grounded: ["请先站在地面上。", "Stand on the ground first."],
    dlc_unavailable: ["红莲资源暂不可用。请确认 NIKKE DLC 已安装后重试。", "Scarlet could not be loaded. Check that the NIKKE DLC is installed and retry."],
    no_ground: ["附近没有安全落点。", "There is no safe spot nearby."],
    spawn_timeout: ["游戏未返回能确认归属的召唤单位。", "The game did not identify a unit belonging to this summon."],
    status_unavailable: ["游戏状态文件暂时无法写入。", "The game could not write its status file."],
    controller_failed: ["同伴控制器未能接管角色。", "The companion controller could not possess the pawn."],
    brain_failed: ["同伴的行为树组件未能启动。", "The companion behavior component could not start."],
    collision_failed: ["同伴碰撞状态未能确认。", "Could not confirm companion collision."],
    visibility_failed: ["同伴显示状态未能确认。", "Could not confirm companion visibility."],
    spawn_failed: ["当前无法召唤这名同伴。", "This companion cannot be summoned right now."],
    tribe_failed: ["暂时无法确认同伴能安全入队。", "The game could not confirm that the companion can join safely."],
    config_error: ["游戏无法读取设置，已使用默认值。", "The game could not read the settings and is using defaults."],
    invalid_config: ["设置中有无效的值。", "One or more settings are invalid."],
    mod_not_installed: ["请先在「设置」页点击「安装」。", "Click Install on the Settings tab first."],
    game_missing: ["请在设置里选择游戏目录。", "Choose the game folder in Settings."],
    ue4ss_missing: ["游戏目录中未检测到 SB-UE4SS 1.3。", "SB-UE4SS 1.3 was not found in the game folder."],
    already_active: ["这名同伴已经在场。", "This companion is already present."],
    not_active: ["这名同伴当前不在场。", "This companion is away."],
    tree_failed: ["同伴暂时无法行动。", "The companion cannot act right now."],
    dismiss_failed: ["游戏未确认同伴离队。", "The game did not confirm the dismissal."],
    teleport_failed: ["游戏未确认召回结果。", "The game did not confirm the recall."],
    cooldown: ["请间隔五秒再召回。", "Wait five seconds between recalls."],
    invalid_id: ["无法识别这名同伴。", "This companion was not recognized."],
    invalid_row: ["这个角色无法作为客串同伴。", "This character is unavailable as a guest."],
    invalid_stance: ["这个战斗指令不可用。", "This combat stance is unavailable."],
    invalid_form: ["这个形态不可用。", "This form is unavailable."],
    form_unavailable: ["游戏未能加载这个形态。", "The game could not load this form."],
    speed_failed: ["无法确认移动速度已恢复。", "Could not verify the movement speed change."],
    suspended: ["MOD 已准备卸载，在游戏里按 Ctrl+R 重新加载后可继续使用。", "The mod is prepared for unloading. Press Ctrl+R in game to reload it."],
    invalid_args: ["无法处理这项操作。", "This action could not be processed."],
    invalid_request: ["无法处理这项操作。", "This action could not be processed."],
    busy: ["小队正在处理上一项操作。", "The squad is still handling the previous action."],
    world_changed: ["游戏正在切换场景。", "The game is changing areas."],
    passive_only: ["这个形态只会跟随。", "This form can only follow."],
    guest_follow_only: ["这名客串同伴只能跟随。", "This guest can only follow."],
    codex_empty: ["请先在图鉴中选择或召唤一个角色。", "Select or summon a Codex character first."],
    session_mismatch: ["游戏已重新连接，本次操作已取消。", "The game reconnected and canceled the previous action."],
    expired: ["这项操作已过期。", "This action has expired."],
    invalid_time: ["游戏与助手的时间不一致。", "The game and assistant clocks differ."],
    unknown_command: ["当前版本不支持这项操作。", "This version does not support the action."],
    handler_error: ["游戏未能完成这项操作。", "The game could not finish the action."],
    interrupted: ["操作被中断，结果待确认。", "The action was interrupted and its result is unknown."],
    timeout: ["游戏未确认结果，请查看小队状态。", "The game did not confirm the result. Check the squad status."],
    io_error: ["无法读写游戏助手文件。", "The assistant could not read or write its game files."],
    no_game_path: ["请先选择游戏目录。", "Choose the game folder first."],
    game_running: ["请先退出游戏。", "Close the game first."],
  };
  const $ = selector => document.querySelector(selector);
  const host = window.chrome?.webview;
  const transport = host ?? window.SCMock;
  const tabs = [...document.querySelectorAll(".tabs button")];
  const waiting = new Map();
  let nextId = 0;
  let language = "zh";
  let page = "squad";
  let config = window.SCConfig.defaults();
  let persistedConfig = config;
  let snapshot = {v: version, type: "state", connected: false};
  let wireConfig;
  let saveCount = 0;
  let runtimeQueue = Promise.resolve();
  let toastTimer;

  const t = (zh, en) => language === "en" ? en : zh;
  const updateBody = () => {
    document.documentElement.dataset.host = Boolean(host);
    document.documentElement.dataset.acrylic = snapshot.acrylic === true;
    document.documentElement.dataset.nativeDrag = snapshot.nativeDrag === true;
    document.documentElement.lang = t("zh-CN", "en");
  };

  function request(type, fields = {}, timeout = 10000) {
    const id = String(++nextId);
    return new Promise(resolve => {
      const fail = code => resolve({v: version, type: "result", id, ok: false, code});
      if (!transport) { fail("offline"); return; }
      const timer = setTimeout(() => { waiting.delete(id); fail("timeout"); }, timeout);
      waiting.set(id, result => { clearTimeout(timer); resolve(result); });
      try { transport.postMessage({v: version, type, id, ...fields}); }
      catch {
        clearTimeout(timer);
        waiting.delete(id);
        fail("io_error");
      }
    });
  }

  function post(type) {
    transport?.postMessage({v: version, type, id: String(++nextId)});
  }

  function notify(text) {
    const notice = $("#notice");
    const bubble = document.createElement("div");
    bubble.className = "toast";
    bubble.textContent = text;
    clearTimeout(toastTimer);
    notice.replaceChildren(bubble);
    toastTimer = setTimeout(() => {
      bubble.classList.add("exiting");
      toastTimer = setTimeout(() => notice.replaceChildren(), 160);
    }, 2120);
  }

  function receipt(code) {
    return t(...(Object.hasOwn(messages, code) ? messages[code] : ["操作未完成。", "The action could not be completed."]));
  }

  function canCommand(snap, cmd) {
    const status = snap.status;
    const commands = status?.features?.commands;
    return snap.connected && (!status?.world?.state || status.world.state === "playable") &&
      (!Array.isArray(commands) || commands.includes(cmd));
  }

  function parseSemver(value) {
    if (typeof value !== "string") return null;
    const match = /^(\d+)\.(\d+)\.(\d+)(?:-beta-([1-9]\d*))?$/.exec(value.trim());
    if (!match) return null;
    return {parts: [Number(match[1]), Number(match[2]), Number(match[3])], beta: match[4] ? Number(match[4]) : 0};
  }

  function olderBuild(actual, expected) {
    const a = parseSemver(actual);
    const b = parseSemver(expected);
    if (!a || !b) return false;
    for (let i = 0; i < 3; i++) {
      if (a.parts[i] !== b.parts[i]) return a.parts[i] < b.parts[i];
    }
    if (a.beta === b.beta) return false;
    if (a.beta === 0) return false;
    if (b.beta === 0) return true;
    return a.beta < b.beta;
  }

  function render() {
    updateBody();
    const pkgVer = snapshot.settings?.packageVersion;
    const betaTag = typeof pkgVer === "string" && pkgVer.includes("-beta-") ? " · BETA" : "";
    const verLabel = pkgVer ? ` · v${pkgVer}${betaTag}` : "";
    $("#brand-sub").textContent = t(`SQUAD LINK${verLabel} · 剑星同伴`, `SQUAD LINK${verLabel}`);
    $(".tabs").setAttribute("aria-label", t("页面", "Pages"));
    const labels = [t("小队", "Squad"), t("图鉴", "Codex"), t("热键", "Hotkeys"), t("设置", "Settings")];
    tabs.forEach((button, index) => {
      button.textContent = labels[index];
      button.setAttribute("aria-selected", page === button.dataset.page);
      button.tabIndex = page === button.dataset.page ? 0 : -1;
    });
    const connected = snapshot.connected === true;
    const link = $(".link");
    if (link.dataset.connected !== String(connected)) {
      link.dataset.connected = connected;
      link.classList.remove("swap-state");
      void link.offsetWidth;
      link.classList.add("swap-state");
    }
    const runtimeBuild = snapshot.status?.build;
    const bundledBuild = snapshot.settings?.packageVersion;
    const staleRuntime = connected && olderBuild(runtimeBuild, bundledBuild);
    $("#link-state").textContent = staleRuntime
      ? t(`游戏已连接 · 运行中 ${runtimeBuild}（游戏内按 Ctrl+R 载入 ${bundledBuild}）`,
          `Game connected · running ${runtimeBuild} (press Ctrl+R in game for ${bundledBuild})`)
      : connected ? t("游戏已连接", "Game connected") : t("游戏未连接", "Game offline");
    $("#window-controls").hidden = !host;
    for (const [action, text] of Object.entries({minimize: t("最小化", "Minimize"), close: t("关闭", "Close")})) {
      const control = $(`[data-window="${action}"]`);
      control.setAttribute("aria-label", text);
      control.title = text;
    }
    $("#squad-page").hidden = page !== "squad";
    $("#codex-page").hidden = page !== "codex";
    const auxiliary = $("#aux-page");
    auxiliary.hidden = page !== "hotkeys" && page !== "settings";
    if (!auxiliary.hidden) auxiliary.setAttribute("aria-labelledby", `tab-${page}`);
    squad.render();
    codex.render(page === "codex");
    window.SCPages?.render(page, {t, config, snapshot, saveConfig, request, command, canCommand, setLanguage, notify});
  }

  function receive(event) {
    const message = event.data;
    if (message?.v !== version) return;
    if (message.type === "result") {
      const settle = waiting.get(message.id);
      if (settle) { waiting.delete(message.id); settle(message); }
      return;
    }
    if (message.type !== "state") return;
    snapshot = message;
    const supplied = message.config;
    if (supplied && typeof supplied === "object") {
      const signature = JSON.stringify(supplied);
      if (signature !== wireConfig) {
        wireConfig = signature;
        persistedConfig = window.SCConfig.defaults(supplied);
        if (!saveCount) config = persistedConfig;
      }
    }
    const lang = message.settings?.language;
    if (lang === "zh" || lang === "en") language = lang;
    render();
  }

  function saveConfig(update) {
    const next = structuredClone(config);
    update(next);
    config = next;
    saveCount++;
    render();
    const performed = runtimeQueue.then(async () => {
      let result = {ok: false, code: "io_error"};
      try {
        result = await request("saveConfig", {config: next}, 20000);
        if (result.ok || result.data?.saved) persistedConfig = next;
      } finally {
        saveCount = Math.max(0, saveCount - 1);
        if (!saveCount) config = persistedConfig;
        render();
      }
      if (result.ok) {
        notify(result.code !== "saved_offline" && snapshot.connected ? t("设置已同步。", "Settings synced.") :
          t("设置已保存，进游戏后生效。", "Settings saved. They apply when the game starts."));
      } else if (result.data?.saved) {
        notify(t("设置已保存，游戏尚未确认同步。", "Settings saved. The game has yet to confirm the update."));
      } else notify(receipt(result.code));
      return result;
    });
    runtimeQueue = performed.catch(() => {});
    return performed;
  }

  async function setLanguage(lang) {
    if (!["zh", "en"].includes(lang)) return {ok: false, code: "invalid_request"};
    const result = await request("saveSettings", {language: lang});
    if (result.ok) { language = lang; render(); }
    else notify(receipt(result.code));
    return result;
  }

  // The host waits up to 15 s for summons and squad-wide commands, 3 s for the rest.
  const longCommands = new Set([
    "summon", "summon_all", "summon_guest", "summon_last_codex", "recall_all", "dismiss_all",
    "clear_codex", "dismiss_guest", "set_guest_combat", "refresh_appearance",
  ]);

  function command(cmd, args, options = {}) {
    const expected = snapshot.status?.session;
    const run = runtimeQueue.then(async () => {
      let result;
      if (!snapshot.connected) result = {ok: false, code: "offline"};
      else if (expected !== snapshot.status?.session) result = {ok: false, code: "session_mismatch"};
      else result = await request("command", {cmd, args}, longCommands.has(cmd) ? 25000 : 10000);
      if (result.ok && result.code === "passive_only") notify(receipt(result.code));
      else {
        const rows = result.data?.results;
        const checked = Array.isArray(rows) && rows.length > 0;
        const complete = options.batch && checked && rows.every(row => row.ok || (cmd === "summon_all" && row.code === "already_active"));
        const partial = options.batch && checked && rows.some(row => row.ok && !row.data?.skipped);
        if ((result.ok || complete) && typeof options.success === "function") notify(options.success(result));
        else if (partial) notify(t("已完成部分小队操作，请查看同伴状态。", "Some squad actions completed. Check the companions' status."));
        else notify(receipt(result.code));
      }
      return result;
    });
    runtimeQueue = run.catch(() => {});
    return run;
  }

  const api = {t, language: () => language, snapshot: () => snapshot, config: () => config, saveConfig, command, canCommand};
  const squad = window.SCSquad.create(api);
  const codex = window.SCCodex.create(api);

  $(".tabs").addEventListener("click", event => {
    const button = event.target.closest("[data-page]");
    if (!button || page === button.dataset.page) return;
    page = button.dataset.page;
    render();
  });
  $(".tabs").addEventListener("keydown", event => {
    const index = tabs.indexOf(event.target);
    if (index === -1) return;
    const next = {
      ArrowLeft: (index + tabs.length - 1) % tabs.length, ArrowRight: (index + 1) % tabs.length,
      Home: 0, End: tabs.length - 1,
    }[event.key];
    if (next === undefined) return;
    event.preventDefault();
    tabs[next].focus();
    tabs[next].click();
  });

  if (host) {
    $("#window-controls").addEventListener("click", async event => {
      const action = event.target.closest("[data-window]")?.dataset.window;
      if (!action) return;
      const result = await request(action);
      if (!result.ok) {
        notify(result.code === "busy" ? t("请等待安装操作完成。", "Wait for the installation operation to finish.") : receipt(result.code));
      }
    });
    $(".top").addEventListener("pointerdown", event => {
      if (!snapshot.nativeDrag && event.button === 0 && event.detail < 2 && !event.target.closest("button")) post("drag");
    });
    $(".top").addEventListener("dblclick", event => {
      if (!snapshot.nativeDrag && !event.target.closest("button")) post("maximize");
    });
  }
  transport?.addEventListener("message", receive);
  render();
  post("ready");
})();
