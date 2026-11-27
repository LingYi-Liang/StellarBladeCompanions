// Hotkeys and Settings share the shell's translation, state and request functions.
(() => {
  "use strict";

  const actions = [
    ["raven", "渡鸦", "Raven"], ["tachy", "迅驰", "Tachy"],
    ["scarlet", "红莲", "Scarlet"], ["recall_all", "全体召回", "Recall all"],
    ["hold_all", "全体待命", "Hold all"],
    ["summon_all", "全体召唤", "Summon all"], ["dismiss_all", "全体解散", "Dismiss all"],
    ["cycle_stance", "切换战斗指令", "Cycle combat stance"],
    ["toggle_pass_through", "切换同伴穿透", "Toggle walk-through"],
    ["summon_last_codex", "再次召唤图鉴角色", "Repeat last Codex summon"],
    ["clear_codex", "清理图鉴召唤物", "Clear Codex summons"]
  ];
  const padButtons = [
    ["FaceButton_Bottom", "A"], ["FaceButton_Right", "B"], ["FaceButton_Left", "X"], ["FaceButton_Top", "Y"],
    ["LeftShoulder", "LB"], ["RightShoulder", "RB"], ["LeftTrigger", "LT"], ["RightTrigger", "RT"],
    ["Special_Left", "View"], ["Special_Right", "Menu"], ["LeftThumbstick", "L3"], ["RightThumbstick", "R3"],
    ["DPad_Up", "↑"], ["DPad_Down", "↓"], ["DPad_Left", "←"], ["DPad_Right", "→"]
  ];
  const keyboardKeys = {
    ArrowUp: ["Up", "↑"], ArrowDown: ["Down", "↓"], ArrowLeft: ["Left", "←"], ArrowRight: ["Right", "→"],
    Space: ["SpaceBar", "Space"], Enter: ["Enter"], Tab: ["Tab"], Backspace: ["BackSpace", "Backspace"],
    Delete: ["Delete"], Insert: ["Insert"], Home: ["Home"], End: ["End"], PageUp: ["PageUp", "Page Up"],
    PageDown: ["PageDown", "Page Down"], CapsLock: ["CapsLock", "Caps Lock"], ScrollLock: ["ScrollLock", "Scroll Lock"],
    NumLock: ["NumLock", "Num Lock"], Pause: ["Pause"],
    ShiftLeft: ["LeftShift", "L Shift"], ShiftRight: ["RightShift", "R Shift"],
    ControlLeft: ["LeftControl", "L Ctrl"], ControlRight: ["RightControl", "R Ctrl"],
    AltLeft: ["LeftAlt", "L Alt"], AltRight: ["RightAlt", "R Alt"],
    Semicolon: ["Semicolon", ";"], Equal: ["Equals", "="], Comma: ["Comma", ","], Minus: ["Hyphen", "-"],
    Period: ["Period", "."], Slash: ["Slash", "/"], Backquote: ["Tilde", "`"], BracketLeft: ["LeftBracket", "["],
    BracketRight: ["RightBracket", "]"], Backslash: ["Backslash", "\\"], Quote: ["Apostrophe", "'"],
    NumpadAdd: ["Add", "Num +"], NumpadSubtract: ["Subtract", "Num −"], NumpadMultiply: ["Multiply", "Num ×"],
    NumpadDivide: ["Divide", "Num ÷"], NumpadDecimal: ["Decimal", "Num ."], NumpadEnter: ["Enter"]
  };
  const digits = ["Zero", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine"];
  digits.forEach((digit, index) => {
    keyboardKeys["Digit" + index] = [digit, String(index)];
    keyboardKeys["Numpad" + index] = ["NumPad" + digit, "Num " + index];
  });
  const labels = new Map(Object.values(keyboardKeys).map(([key, label]) => [key.toLowerCase(), label ?? key]));
  padButtons.forEach(([key, label]) => labels.set("gamepad_" + key.toLowerCase(), label));

  const mockScenarios = [
    ["online", "在场", "Present"], ["standby", "待命", "Standby"], ["combat", "战斗", "Combat"],
    ["offline", "离线", "Offline"], ["no-dlc", "缺少 DLC", "Missing DLC"], ["paused", "暂停", "Paused"]
  ];
  const errors = {
    cancelled: ["已取消。", "Canceled."],
    game_missing: ["请选择《剑星》的安装目录。", "Select the Stellar Blade installation folder."],
    invalid_game_path: ["此目录中找不到《剑星》。", "Stellar Blade was not found in this folder."],
    game_running: ["请先退出游戏再管理 MOD。", "Exit the game before managing the mod."],
    ue4ss_missing: ["请先安装 UE4SS。", "Install UE4SS first."],
    package_missing: ["找不到随助手提供的安装文件。", "The bundled mod files are missing."],
    rollback_unavailable: ["当前没有可回退的版本。", "There is no previous version to restore."],
    up_to_date: ["已经是最新版本。", "Already up to date."],
    update_unconfigured: ["此版本未配置更新来源。", "No update source is configured for this build."],
    install_failed: ["安装未完成，请查看诊断。", "Installation did not complete. Check diagnostics."],
    uninstall_failed: ["卸载未完成，请查看诊断。", "Uninstall did not complete. Check diagnostics."],
    update_failed: ["更新未完成，请查看诊断。", "The update did not complete. Check diagnostics."],
    rollback_failed: ["回退未完成，请查看诊断。", "Rollback did not complete. Check diagnostics."],
    io_error: ["无法读写文件，请查看诊断。", "The files could not be read or written. Check diagnostics."],
    invalid_request: ["无法保存这项设置。", "This setting could not be saved."],
    busy: ["请等待当前操作完成。", "Wait for the current operation to finish."]
  };
  const completed = {
    install: ["同伴 MOD 已安装。", "The companion mod was installed."],
    uninstall: ["同伴 MOD 已卸载。", "The companion mod was uninstalled."],
    update: ["同伴 MOD 已更新。", "The companion mod was updated."],
    rollback: ["同伴 MOD 已回退。", "The previous version was restored."],
    selectGame: ["已选定游戏目录。", "Game folder selected."],
    setGamePath: ["已保存游戏目录。", "Game folder saved."]
  };

  let context, currentPage, root;
  let recording, frame, bindingNote = "";
  let pathDraft = null;
  let operation = null;
  let renderedKey;

  function t(zh, en) { return context.t(zh, en); }

  function html(value) {
    return String(value ?? "").replace(/[&<>"']/g, char => ({
      "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;"
    })[char]);
  }

  function isUnbound(name) {
    return typeof name !== "string" || !name || name.toLowerCase() === "none";
  }

  function keyLabel(name) {
    if (isUnbound(name)) return "—";
    return labels.get(name.toLowerCase()) ?? name;
  }

  function recordLabel(type) {
    return type === "keyboard" ? t("按下键盘键…", "Press a key…") : t("按下手柄键…", "Press a controller button…");
  }

  function actionName(action) {
    if (action === "modifier") return t("手柄修饰键", "Controller modifier");
    const details = actions.find(([name]) => name === action);
    return details ? t(details[1], details[2]) : action;
  }

  function findConflict(keys, device, action, name) {
    if (isUnbound(name)) return null;
    for (const group of ["keyboard", "gamepad"]) {
      for (const [otherAction, otherKey] of Object.entries(keys[group])) {
        if (group === device && otherAction === action) continue;
        if (isUnbound(otherKey)) continue;
        if (otherKey.toLowerCase() === name.toLowerCase()) return otherAction;
      }
    }
    return null;
  }

  function bindingButton(device, action) {
    const raw = context.config.keys[device][action];
    const unbound = isUnbound(raw);
    const key = unbound ? t("未设置", "Unbound") : keyLabel(raw);
    const combination = !unbound && device === "gamepad" && action !== "modifier";
    const modifier = combination ? keyLabel(context.config.keys.gamepad.modifier) : "";
    const binding = combination ? modifier + " + " + key : key;
    const clearButton = !unbound && action !== "modifier"
      ? `<button type="button" class="ghost binding-clear" data-clear-bind="${device}:${action}"
          title="${html(t("清除快捷键", "Clear shortcut"))}"
          aria-label="${html(t("清除", "Clear") + " " + actionName(action) + " · " +
            (device === "keyboard" ? t("键盘", "Keyboard") : t("手柄", "Controller")))}">×</button>`
      : "";
    return `<span class="binding-cell"><button type="button" class="ghost binding${unbound ? " is-unbound" : ""}" data-bind="${device}:${action}"
      aria-label="${html(t("录制", "Record") + " " + actionName(action) + " · " +
        (device === "keyboard" ? t("键盘", "Keyboard") : t("手柄", "Controller")) + " · " + binding)}"
      title="${html(binding)}" aria-pressed="false">
      <span class="binding-key">${combination ? `<kbd>${html(modifier)}</kbd><span>+</span>` : ""}<kbd>${html(key)}</kbd></span>
      <span class="binding-listen" aria-hidden="true">${recordLabel(device)}</span></button>${clearButton}</span>`;
  }

  function card(title, subtitle, body, wide = false) {
    return `<section class="card${wide ? " wide" : ""}"><h4>${title}<small>${subtitle}</small></h4>${body}</section>`;
  }

  function hotkeys() {
    const rows = actions.map(([action]) => `<tr><th scope="row">${actionName(action)}</th>
      <td>${bindingButton("keyboard", action)}</td><td>${bindingButton("gamepad", action)}</td></tr>`).join("");
    return `
      <div class="head aux-head"><h1 class="name">${t("热键", "Hotkeys")}</h1>
        <button class="ghost reset" type="button" data-reset-keys>${t("恢复默认", "Restore defaults")}</button></div>
      <div class="grid aux-grid">
        ${card(t("按键录制", "Record bindings"), "BINDINGS", `
          <table class="bindings">
            <thead><tr><th scope="col">${t("操作", "Action")}</th>
            <th scope="col">${t("键盘", "Keyboard")}</th><th scope="col">${t("手柄组合键", "Controller combo")}</th></tr></thead>
            <tbody>${rows}</tbody>
          </table>
          <p class="desc">${t("点选键位后按下新键；按 Esc 取消录制，点右侧 × 可清除快捷键。", "Select a binding and press a new key or button. Press Esc to cancel, or click × to unbind.")}</p>
          <p class="aux-note" data-binding-note role="status" aria-live="polite"></p>`, true)}
        ${card(t("手柄修饰键", "Controller modifier"), "MODIFIER", `
          <div class="row"><div><span>${t("所有手柄组合共用", "Shared by all controller combos")}</span>
            <small>${t("游戏内先按住修饰键，再按对应的手柄键。", "Hold the modifier first, then press the assigned controller button.")}</small></div>
            ${bindingButton("gamepad", "modifier")}</div>`, true)}
      </div>`;
  }

  function installButtons(state) {
    const unavailable = !state.gameFound || !state.ue4ss || state.gameRunning || state.installBusy;
    const updateLabel = state.bundledUpdateAvailable && state.packageVersion
      ? t(`更新至 ${state.packageVersion}`, `Update to ${state.packageVersion}`)
      : t("检查更新", "Check for updates");
    const controls = [
      ["install", t("安装", "Install"), unavailable],
      ["uninstall", t("卸载", "Uninstall"), unavailable || !state.installed],
      ["update", updateLabel, unavailable || !(state.updateConfigured || state.bundledUpdateAvailable)],
      ["rollback", t("回退", "Roll back"), unavailable || !state.rollbackAvailable]
    ];
    return `<div class="aux-actions">${controls.map(([id, label, disabled]) =>
      `<button class="ghost" type="button" data-operation="${id}" ${disabled || operation ? "disabled" : ""}>${label}</button>`
    ).join("")}</div>`;
  }

  function diagnostics(state) {
    const info = state.diagnostics ?? {};
    const status = state.status ?? {};
    const rows = [
      [t("连接", "Connection"), state.connected ? t("已连接", "Connected") : t("未连接", "Offline")],
      [t("运行时目录", "Runtime folder"), info.runtimePath],
      [t("运行时版本", "Runtime version"), status.build],
      [t("会话", "Session"), status.session],
      [t("文件通信", "File connection"), info.connection],
      [t("最近一次操作", "Last operation"), info.detail],
      [t("配置错误", "Configuration error"), status.features?.config_error],
      [t("窗口背景", "Window background"), state.acrylic ? "Acrylic" : "CSS"]
    ];
    return `<details class="aux-diagnostics">
      <summary>${t("运行时诊断", "Runtime diagnostics")}</summary>
      <dl>${rows.map(([name, value]) => `<dt>${name}</dt><dd>${html(value || "—")}</dd>`).join("")}</dl>
      ${status.protocol ? `<details><summary>${t("状态详情", "Status details")}</summary>
        <pre>${html(JSON.stringify(status, null, 2))}</pre></details>` : ""}
    </details>`;
  }

  function settings() {
    const { snapshot, config } = context;
    const state = snapshot.settings ?? {};
    const managing = operation || state.installBusy;
    const path = pathDraft ?? state.gamePath ?? "";
    const status = state.installed
      ? t("已安装", "Installed") + (state.installedVersion ? " · " + html(state.installedVersion) : "")
      : t("未安装", "Not installed");
    const installHint = !state.gameFound ? t("请选择《剑星》的安装目录。", "Select the Stellar Blade installation folder.")
      : !state.ue4ss ? t("安装同伴 MOD 前需要 UE4SS。", "UE4SS is needed to install the companion mod.")
      : state.gameRunning ? t("退出游戏后即可管理 MOD。", "Exit the game to manage the mod.")
      : !(state.updateConfigured || state.bundledUpdateAvailable)
        ? t("此版本未配置更新来源。", "No update source is configured for this build.") : "";
    const tribe = config.tribe_mode;
    const language = state.language === "en" ? "en" : "zh";
    const notices = t("游戏内提示", "In-game notices");
    return `
      <div class="head aux-head"><h1 class="name">${t("设置", "Settings")}</h1></div>
      <div class="grid aux-grid">
        ${card(t("游戏目录", "Game folder"), "DIRECTORY", `
          <form class="path-form">
            <input type="text" name="gamePath" aria-label="${t("游戏目录", "Game folder")}"
              autocomplete="off" spellcheck="false" value="${html(path)}" ${managing ? "disabled" : ""}
              placeholder="${t("选择或输入游戏目录", "Choose or enter the game folder")}">
            <button type="submit" class="ghost" ${managing ? "disabled" : ""}>${t("保存目录", "Save folder")}</button>
            <button type="button" class="ghost" data-operation="selectGame" ${managing ? "disabled" : ""}>${t("浏览…", "Browse…")}</button>
          </form>
          <div class="row"><span>UE4SS</span>
            <span class="val">${state.ue4ss ? t("已检测到", "Detected") : t("未检测到", "Missing")}</span></div>`, true)}
        ${card(t("MOD 管理", "Mod management"), "INSTALL", `
          <div class="row"><span>${t("安装状态", "Installation")}</span><span class="val">${status}</span></div>
          <div class="row"><span>${t("随助手提供的版本", "Bundled version")}</span>
            <span class="val">${html(state.packageVersion || "—")}</span></div>
          ${state.rollbackVersion ? `<div class="row"><span>${t("可回退版本", "Previous version")}</span>
            <span class="val">${html(state.rollbackVersion)}</span></div>` : ""}
          ${installButtons(state)}
          <p class="desc">${installHint}</p>`)}
        ${card(t("小队偏好", "Squad preferences"), "SQUAD", `
          <div class="row"><span>${t("阵营策略", "Enemy targeting")}</span></div>
          <div class="seg aux-tribe" role="group" aria-label="${t("阵营策略", "Enemy targeting")}">
            <button type="button" data-tribe="npc" aria-pressed="${tribe === "npc"}">${t("同伴会被敌人攻击（默认）", "Enemies can attack companions (default)")}</button>
            <button type="button" data-tribe="drone" aria-pressed="${tribe === "drone"}">${t("同伴不会被攻击", "Enemies ignore companions")}</button>
          </div>
          <div class="row aux-restore"><div><span>${t("恢复上次小队", "Restore the last squad")}</span>
            <small>${t("重新开游戏时自动召唤上次的小队。换图、快速旅行时小队始终保留。", "Summon the last squad when the game starts. The squad always stays across map changes and fast travel.")}</small></div>
            <button type="button" class="sw" role="switch" data-restore aria-checked="${config.restore_squad}"
              aria-label="${t("恢复上次小队", "Restore the last squad")}"></button></div>
          <div class="row aux-restore"><div><span>${t("同伴可穿透", "Walk through companions")}</span>
            <small>${t("同伴不会挡住伊芙，伊芙可以直接穿过她们。", "Companions never block EVE; she walks right through them.")}</small></div>
            <button type="button" class="sw" role="switch" data-pass-through aria-checked="${config.pass_through}"
              aria-label="${t("同伴可穿透", "Walk through companions")}"></button></div>
          <div class="row aux-restore"><div><span>${t("原版高攻 AI", "Vanilla Boss AI")}</span>
            <small>${t("Boss 同伴参战时启用原版高欲望 AI 连招与追击。", "Use high-aggression vanilla Boss AI movesets in combat.")}</small></div>
            <button type="button" class="sw" role="switch" data-native-ai aria-checked="${config.native_ai !== false}"
              aria-label="${t("原版高攻 AI", "Vanilla Boss AI")}"></button></div>
          <div class="row aux-restore"><span>${notices}</span>
            <button type="button" class="sw" role="switch" data-notices aria-checked="${config.notices}"
              aria-label="${notices}"></button></div>`)}
        ${card(t("语言", "Language"), "LANGUAGE", `
          <div class="seg aux-language" role="group" aria-label="${t("语言", "Language")}">
            <button type="button" data-language="zh" aria-pressed="${language === "zh"}">中文</button>
            <button type="button" data-language="en" aria-pressed="${language === "en"}">English</button>
          </div>`, true)}
        ${snapshot.mock ? card(t("预览状态", "Preview state"), "PREVIEW", `
          <div class="scene aux-scenarios" role="group" aria-label="${t("预览状态", "Preview state")}">
            ${mockScenarios.map(([id, zh, en]) => `<button type="button" data-scenario="${id}"
              aria-pressed="${snapshot.scenario === id}">${t(zh, en)}</button>`).join("")}
          </div>`, true) : ""}
        <section class="card wide">${diagnostics(snapshot)}</section>
      </div>`;
  }

  function redraw() {
    const oldGrid = root.querySelector(".aux-grid");
    const scrollTop = oldGrid?.scrollTop ?? 0;
    const details = Array.from(root.querySelectorAll("details"), entry => entry.open);
    const focused = root.contains(document.activeElement) ? document.activeElement : null;
    const focusAttrs = ["data-bind", "data-language", "data-tribe", "data-restore", "data-pass-through",
      "data-native-ai", "data-notices", "data-operation", "data-scenario", "name", "data-reset-keys"];
    const focusAttr = focusAttrs.find(attr => focused?.hasAttribute(attr));
    const focusValue = focusAttr ? focused.getAttribute(focusAttr) : null;
    const range = focused?.name === "gamePath" ? [focused.selectionStart, focused.selectionEnd] : null;
    root.innerHTML = currentPage === "hotkeys" ? hotkeys() : settings();
    root.querySelector(".aux-grid").scrollTop = scrollTop;
    root.querySelectorAll("details").forEach((entry, index) => { entry.open = details[index] ?? false; });
    if (focusAttr) {
      const replacement = [...root.querySelectorAll(`[${focusAttr}]`)]
        .find(el => el.getAttribute(focusAttr) === focusValue);
      replacement?.focus({ preventScroll: true });
      if (replacement && range) replacement.setSelectionRange(...range);
    }
    showRecording();
  }

  function showRecording() {
    const note = root.querySelector("[data-binding-note]");
    if (note) note.textContent = bindingNote;
    for (const button of root.querySelectorAll("[data-bind]")) {
      button.setAttribute("aria-pressed", String(button.dataset.bind === recording?.field));
    }
  }

  function finishRecording(message = "") {
    cancelAnimationFrame(frame);
    frame = undefined;
    recording = null;
    bindingNote = message;
    showRecording();
  }

  function acceptBinding(name) {
    const { device, action } = recording;
    const keys = context.config.keys;
    const clash = findConflict(keys, device, action, name);
    if (clash) {
      const description = t(
        `${keyLabel(name)} 已用于「${actionName(clash)}」，请按其他键。`,
        `${keyLabel(name)} is assigned to ${actionName(clash)}. Press a different key or button.`
      );
      bindingNote = description;
      showRecording();
      return;
    }
    finishRecording();
    if (keys[device][action] !== name) {
      void context.saveConfig(config => { config.keys[device][action] = name; });
    }
  }

  function presentPads() {
    try { return Array.from(navigator.getGamepads?.() ?? []).filter(pad => pad?.mapping === "standard"); }
    catch { return []; }
  }

  function readButtons(pad) {
    return padButtons.map((_, index) => {
      const button = pad.buttons[index];
      return button?.pressed === true || button?.value > 0.6;
    });
  }

  function readController() {
    const pads = presentPads();
    for (const pad of pads) {
      const before = recording.pads.get(pad.index);
      const pressed = readButtons(pad);
      recording.pads.set(pad.index, pressed);
      const index = before ? pressed.findIndex((held, i) => held && !before[i]) : -1;
      if (index >= 0) {
        acceptBinding("Gamepad_" + padButtons[index][0]);
        if (!recording) return;
        break;
      }
    }
    for (const index of recording.pads.keys()) {
      if (!pads.some(pad => pad.index === index)) recording.pads.delete(index);
    }
    frame = requestAnimationFrame(readController);
  }

  function startRecording(field) {
    if (recording?.field === field) { finishRecording(); return; }
    finishRecording();
    const [device, action] = field.split(":");
    recording = { field, device, action };
    if (device === "gamepad") {
      const pads = presentPads();
      recording.pads = new Map(pads.map(pad => [pad.index, readButtons(pad)]));
      if (!pads.length) {
        bindingNote = t("请连接手柄。首次录制时按一下手柄，再按要绑定的键。",
          "Connect a controller. Press any button to wake it, then press the button you want to record.");
      }
      frame = requestAnimationFrame(readController);
    }
    showRecording();
  }

  function onKey(event) {
    if (!recording || currentPage !== "hotkeys" || root.hidden) return;
    if (event.key === "Escape") {
      event.preventDefault();
      event.stopImmediatePropagation();
      finishRecording(t("已取消录制。", "Recording canceled."));
      return;
    }
    if (recording.device !== "keyboard" || event.repeat || event.isComposing) return;
    if (event.code === "Tab") { finishRecording(); return; }
    event.preventDefault();
    event.stopImmediatePropagation();
    const code = event.code ?? "";
    const name = keyboardKeys[code]?.[0] ??
      (/^[a-z]$/i.test(event.key) ? event.key.toUpperCase()
        : /^Key[A-Z]$/.test(code) ? code.slice(3) : /^F(?:[1-9]|1[0-2])$/.test(code) ? code : null);
    if (name) acceptBinding(name);
    else {
      bindingNote = t("请按另一个键。", "Press a different key.");
      showRecording();
    }
  }

  async function manage(type, params = {}) {
    if (operation) return;
    operation = type;
    redraw();
    try {
      const response = await context.request(type, params, type === "selectGame" ? 900000 : 65000);
      if (response.ok && (type === "selectGame" || type === "setGamePath")) pathDraft = null;
      if (response.code === "cancelled") return;
      const message = errors[response.code] ?? (response.ok ? completed[type] : null);
      context.notify(message ? t(...message) : t("操作未完成，请查看诊断。", "The operation did not complete. Check diagnostics."));
    } catch {
      context.notify(t(...errors.io_error));
    } finally {
      operation = null;
      if (currentPage === "settings" && !root.hidden) redraw();
    }
  }

  function onClick(event) {
    const button = event.target.closest("button");
    if (!button || button.disabled) return;
    const data = button.dataset;
    if (data.bind) startRecording(data.bind);
    else if (data.clearBind) {
      finishRecording();
      const [device, action] = data.clearBind.split(":");
      if (action !== "modifier" && context.config.keys[device][action] !== "None") {
        void context.saveConfig(config => { config.keys[device][action] = "None"; });
      }
    }
    else if (data.resetKeys !== undefined) {
      finishRecording();
      void context.saveConfig(config => { config.keys = window.SCConfig.defaults().keys; });
    } else if (data.operation) void manage(data.operation);
    else if (data.tribe && data.tribe !== context.config.tribe_mode) {
      void context.saveConfig(config => { config.tribe_mode = data.tribe; });
    } else if (data.restore !== undefined) {
      void context.saveConfig(config => { config.restore_squad = !config.restore_squad; });
    } else if (data.passThrough !== undefined) {
      void context.saveConfig(config => { config.pass_through = !config.pass_through; });
    } else if (data.nativeAi !== undefined) {
      void context.saveConfig(config => { config.native_ai = config.native_ai === false; });
    } else if (data.notices !== undefined) {
      void context.saveConfig(config => { config.notices = !config.notices; });
    } else if (data.language && data.language !== context.snapshot.settings?.language) {
      void context.setLanguage(data.language);
    } else if (data.scenario) window.SCMock?.setScenario(data.scenario);
  }

  function render(page, nextContext) {
    context = nextContext;
    if (!root) {
      root = document.querySelector("#aux-page");
      root.addEventListener("click", onClick);
      root.addEventListener("input", event => {
        if (event.target.name === "gamePath") pathDraft = event.target.value;
      });
      root.addEventListener("submit", event => {
        event.preventDefault();
        const path = root.querySelector('[name="gamePath"]').value.trim();
        if (path) void manage("setGamePath", { path });
        else context.notify(t(...errors.invalid_game_path));
      });
      document.addEventListener("keydown", onKey, true);
    }
    if (currentPage !== page) {
      finishRecording();
      root.replaceChildren();
      renderedKey = undefined;
    }
    currentPage = page;
    if (page === "hotkeys" || page === "settings") {
      const { config, snapshot } = context;
      const key = page === "hotkeys"
        ? JSON.stringify([t("zh", "en"), config.keys])
        : JSON.stringify([t("zh", "en"), snapshot.settings, snapshot.connected, snapshot.scenario, snapshot.acrylic,
          snapshot.diagnostics, snapshot.status?.build, snapshot.status?.session, snapshot.status?.features?.config_error,
          config.tribe_mode, config.restore_squad, config.pass_through, config.native_ai, config.notices]);
      if (key !== renderedKey) {
        const animate = renderedKey === undefined;
        renderedKey = key;
        redraw();
        if (animate) root.querySelector(".aux-grid").classList.add("swap");
      } else {
        const deviceStatus = root.querySelector(".aux-diagnostics pre");
        if (deviceStatus && snapshot.status) deviceStatus.textContent = JSON.stringify(snapshot.status, null, 2);
      }
    }
  }

  window.SCPages = { render, keyLabel };
})();
