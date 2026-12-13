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
    ["FaceButton_Bottom", "A", "A / ×"], ["FaceButton_Right", "B", "B / ○"],
    ["FaceButton_Left", "X", "X / □"], ["FaceButton_Top", "Y", "Y / △"],
    ["LeftShoulder", "LB", "LB / L1"], ["RightShoulder", "RB", "RB / R1"],
    ["LeftTrigger", "LT", "LT / L2"], ["RightTrigger", "RT", "RT / R2"],
    ["Special_Left", "View", "View / Share"], ["Special_Right", "Menu", "Menu / Options"],
    ["LeftThumbstick", "L3", "L3"], ["RightThumbstick", "R3", "R3"],
    ["DPad_Up", "↑", "↑"], ["DPad_Down", "↓", "↓"], ["DPad_Left", "←", "←"], ["DPad_Right", "→", "→"]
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
    ue4ss_missing: ["请先安装剑星专用 SB-UE4SS 1.3。", "Install SB-UE4SS 1.3 first."],
    package_missing: ["找不到随助手提供的安装文件。", "The bundled mod files are missing."],
    rollback_unavailable: ["当前没有可回退的版本。", "There is no previous version to restore."],
    up_to_date: ["已经是最新版本。", "Already up to date."],
    update_unconfigured: ["此版本未配置更新来源。", "No update source is configured for this build."],
    install_failed: ["安装未完成，请查看诊断。", "Installation did not complete. Check diagnostics."],
    uninstall_failed: ["卸载未完成，请查看诊断。", "Uninstall did not complete. Check diagnostics."],
    update_failed: ["更新未完成，请查看诊断。", "The update did not complete. Check diagnostics."],
    rollback_failed: ["回退未完成，请查看诊断。", "Rollback did not complete. Check diagnostics."],
    io_error: ["无法读写文件，请查看诊断。", "The files could not be read or written. Check diagnostics."],
    timeout: ["操作超时，请稍后重试或查看诊断。", "The operation timed out. Try again or check diagnostics."],
    invalid_request: ["无法保存这项设置。", "This setting could not be saved."],
    busy: ["请等待当前操作完成。", "Wait for the current operation to finish."]
  };
  const completed = {
    install: ["同伴 MOD 已安装。", "The companion mod was installed."],
    uninstall: ["同伴 MOD 已卸载。", "The companion mod was uninstalled."],
    update: ["同伴 MOD 已更新。", "The companion mod was updated."],
    rollback: ["同伴 MOD 已回退。", "The previous version was restored."],
    applyVersion: ["已切换至所选版本。", "Switched to the selected version."],
    restarting: ["正在重启助手并切换版本…", "Restarting the assistant into the selected version…"],
    selectGame: ["已选定游戏目录。", "Game folder selected."],
    setGamePath: ["已保存游戏目录。", "Game folder saved."]
  };

  const sectionHeaders = new Set(["新增内容", "体验调整", "问题修复", "What's new", "Adjustments", "Fixes"]);

  let context, currentPage, root;
  let recording, frame, bindingNote = "", wakeHint = false;
  let pathDraft = null;
  let operation = null;
  let refreshBusy = false;
  let composing = false;
  let pointerActive = false;
  let deferredRedraw = false;
  let updateCheck = { checking: false, latest: false, offer: null, error: null };
  let renderedKey;

  function t(zh, en) { return context.t(zh, en); }

  function html(value) {
    return String(value ?? "").replace(/[&<>"']/g, char => ({
      "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;"
    })[char]);
  }

  function formatInline(value) {
    return html(value).replace(/~~(.+?)~~/g, "<s>$1</s>");
  }

  function parseSemver(value) {
    if (typeof value !== "string") return null;
    const match = /^(\d+)\.(\d+)\.(\d+)(?:-beta-([1-9]\d*))?$/.exec(value.trim());
    if (!match) return null;
    return {
      base: `${match[1]}.${match[2]}.${match[3]}`,
      parts: [Number(match[1]), Number(match[2]), Number(match[3])],
      beta: match[4] ? Number(match[4]) : 0
    };
  }

  function compareVersions(left, right) {
    const a = parseSemver(left);
    const b = parseSemver(right);
    if (!a || !b) return String(left ?? "").localeCompare(String(right ?? ""));
    for (let i = 0; i < 3; i++) {
      if (a.parts[i] !== b.parts[i]) return a.parts[i] - b.parts[i];
    }
    if (a.beta === b.beta) return 0;
    if (a.beta === 0) return 1;
    if (b.beta === 0) return -1;
    return a.beta - b.beta;
  }

  function parseNotes(notes, lang) {
    const lines = Array.isArray(notes?.[lang]) ? notes[lang]
      : Array.isArray(notes?.zh) ? notes.zh
      : Array.isArray(notes?.en) ? notes.en : [];
    if (!lines.length) return null;
    const title = String(lines[0] ?? "");
    const sections = [];
    let current = null;
    for (let i = 1; i < lines.length; i++) {
      const line = String(lines[i] ?? "").trim();
      if (!line) continue;
      if (sectionHeaders.has(line)) {
        current = { heading: line, items: [] };
        sections.push(current);
      } else {
        if (!current) {
          current = { heading: t("更新要点", "Highlights"), items: [] };
          sections.push(current);
        }
        current.items.push(line);
      }
    }
    return { title, sections };
  }

  function buildPreviewBulletin(version, lang) {
    const parsed = parseSemver(version);
    if (!parsed || parsed.beta <= 0) return null;
    const entry = window.SCPreviewNotes?.[parsed.base];
    if (!entry) return null;
    const groupDefs = [
      ["added", t("新增内容", "What's new")],
      ["adjustments", t("体验调整", "Adjustments")],
      ["fixes", t("问题修复", "Fixes")]
    ];
    const sections = [];
    for (const [field, heading] of groupDefs) {
      const chains = Array.isArray(entry[field]) ? entry[field] : [];
      const items = [];
      for (const chain of chains) {
        if (!Array.isArray(chain)) continue;
        const visible = chain.filter(rev => (rev.since || 1) <= parsed.beta);
        if (!visible.length) continue;
        const latest = visible[visible.length - 1];
        const text = latest[lang] || latest.zh || latest.en || "";
        if (!text) continue;
        items.push(latest.deprecated ? `~~${text}~~` : text);
      }
      if (items.length) sections.push({ heading, items });
    }
    return {
      title: entry.title?.[lang] || entry.title?.zh || entry.title?.en || version,
      base: entry.base || null,
      sections
    };
  }

  function renderBulletinBody(bulletin) {
    if (!bulletin) return `<p class="desc">${t("暂无更新说明。", "No release notes available.")}</p>`;
    return `<div class="bulletin-body">
      ${bulletin.title ? `<p class="bulletin-lead">${formatInline(bulletin.title)}</p>` : ""}
      ${bulletin.base ? `<p class="bulletin-sub">${t(`基于正式版 v${html(bulletin.base)} 的内测累积改动`, `Cumulative beta changes since v${html(bulletin.base)}`)}</p>` : ""}
      ${bulletin.sections.map(sec => `
        <div class="bulletin-sec">
          <h5>${html(sec.heading)}</h5>
          <ul>${sec.items.map(item => `<li>${formatInline(item)}</li>`).join("")}</ul>
        </div>`).join("")}
    </div>`;
  }

  function shortDate(iso) {
    if (typeof iso !== "string" || !iso) return "";
    const match = /^(\d{4}-\d{2}-\d{2})/.exec(iso);
    return match ? match[1] : "";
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
    const quickButtons = padButtons.map(([key, , dualLabel]) =>
      `<button type="button" class="ghost pad-pick" data-pick-pad="Gamepad_${key}">${html(dualLabel)}</button>`
    ).join("");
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
          <p class="desc">${t("点选键位后按下新键（手柄录制时也可直接点选下方键位，兼容 RT / R2）；按 Esc 取消录制，点右侧 × 可清除快捷键。", "Select a binding and press a new key or button (or click a controller button below when Steam intercepts triggers like RT / R2). Press Esc to cancel, or click × to unbind.")}</p>
          <p class="aux-note" data-binding-note role="status" aria-live="polite"></p>`, true)}
        ${card(t("手柄修饰键", "Controller modifier"), "MODIFIER", `
          <div class="row"><div><span>${t("所有手柄组合共用", "Shared by all controller combos")}</span>
            <small>${t("游戏内先按住修饰键，再按对应的手柄键。", "Hold the modifier first, then press the assigned controller button.")}</small></div>
            ${bindingButton("gamepad", "modifier")}</div>`, true)}
        <section class="card wide pad-picker" data-pad-picker hidden>
          <div class="pad-picker-head">
            <span data-pad-picker-title></span>
            <button type="button" class="ghost pad-cancel" data-cancel-bind>${t("取消录制", "Cancel")}</button>
          </div>
          <div class="pad-picker-grid" role="group" aria-label="${t("手柄键位直选", "Controller buttons")}">${quickButtons}</div>
        </section>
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
    return `<details class="aux-diagnostics" data-detail="diagnostics">
      <summary>${t("运行时诊断", "Runtime diagnostics")}</summary>
      <dl>${rows.map(([name, value]) => `<dt>${name}</dt><dd>${html(value || "—")}</dd>`).join("")}</dl>
      ${status.protocol ? `<details data-detail="diagnostics-raw"><summary>${t("状态详情", "Status details")}</summary>
        <pre></pre></details>` : ""}
    </details>`;
  }

  function renderVersionHistory(state, lang, managing) {
    const changelog = Array.isArray(window.SCChangelog) ? window.SCChangelog : [];
    const localList = Array.isArray(state.localVersions) ? state.localVersions : [];
    const localSet = new Set(localList);
    const byVer = new Map();
    for (const item of changelog) {
      if (item?.version) byVer.set(item.version, { ...item });
    }
    for (const ver of localList) {
      if (!byVer.has(ver)) {
        byVer.set(ver, { version: ver, date: "", canSwitch: true, notes: null });
      }
    }
    if (updateCheck.offer?.version && !byVer.has(updateCheck.offer.version)) {
      byVer.set(updateCheck.offer.version, {
        version: updateCheck.offer.version,
        date: updateCheck.offer.date || "",
        canSwitch: true,
        notes: updateCheck.offer.notes || null
      });
    }
    const entries = [...byVer.values()].sort((a, b) => compareVersions(b.version, a.version));
    const currentApp = state.packageVersion || "";
    const currentMod = state.installed ? (state.installedVersion || "") : "";
    const baseline = currentApp || currentMod || "0.0.0";
    const blocked = !state.gameFound || !state.ue4ss || state.gameRunning || managing;

    return `<details class="aux-history" data-detail="history">
      <summary>${t("历史版本与一键版本回退", "Version history & rollback")}</summary>
      <p class="desc">${t(
        "升级或回退版本会同步替换桌面助手与游戏内模组，完成后直接变为所选版本号，个人设置与上次小队自动保留（需先退出游戏）。",
        "Switching or rolling back replaces both the desktop assistant and the in-game mod with the selected version while preserving your settings (exit the game first)."
      )}</p>
      <div class="history-list">
        ${entries.map(entry => {
          const ver = entry.version;
          const parsedVer = parseSemver(ver);
          const isBeta = parsedVer && parsedVer.beta > 0;
          const isActive = ver === currentApp && (!state.installed || ver === currentMod);
          const isLocal = localSet.has(ver);
          const switchable = !isActive && (entry.canSwitch !== false || isLocal);
          const canApply = switchable && !blocked && (isLocal || state.updateConfigured);
          const isRollback = compareVersions(ver, baseline) < 0;
          const actionLabel = isRollback
            ? t(`回退至 v${ver}`, `Roll back to v${ver}`)
            : t(`切换至 v${ver}`, `Switch to v${ver}`);
          const bulletin = isBeta ? buildPreviewBulletin(ver, lang) : parseNotes(entry.notes, lang);
          const dateText = shortDate(entry.date);
          return `<div class="history-item${isActive ? " is-current" : ""}">
            <div class="history-head">
              <div class="history-meta">
                <b>v${html(ver)}</b>
                ${dateText ? `<span class="history-date">${html(dateText)}</span>` : ""}
                ${isBeta ? `<span class="ver-chip is-beta">${t("内测版", "BETA")}</span>` : ""}
                ${isActive ? `<span class="ver-chip">${t("当前版本", "Current")}</span>` : ""}
                ${!isActive && isLocal ? `<span class="ver-chip is-muted">${t("本地已缓存", "Cached")}</span>` : ""}
              </div>
              ${switchable ? `<button type="button" class="ghost aux-inline-btn" data-apply-version="${html(ver)}" ${canApply ? "" : "disabled"}>${html(actionLabel)}</button>` : ""}
            </div>
            ${bulletin?.title ? `<p class="history-summary">${formatInline(bulletin.title)}</p>` : ""}
          </div>`;
        }).join("")}
      </div>
    </details>`;
  }

  function settings() {
    const { snapshot, config } = context;
    const state = snapshot.settings ?? {};
    const managing = Boolean(operation || state.installBusy || updateCheck.checking);
    const path = pathDraft ?? state.gamePath ?? "";
    const status = state.installed
      ? t("已安装", "Installed") + (state.installedVersion ? " · " + html(state.installedVersion) : "")
      : t("未安装", "Not installed");
    const installHint = !state.gameFound ? t("请选择《剑星》的安装目录。", "Select the Stellar Blade installation folder.")
      : !state.ue4ss ? t("安装同伴 MOD 前需先在游戏目录安装剑星专用 SB-UE4SS 1.3。", "SB-UE4SS 1.3 must be installed in the game folder before installing the mod.")
      : state.gameRunning ? t("退出游戏后即可安装、升级或回退版本。", "Exit the game to install, update, or roll back versions.")
      : !(state.updateConfigured || state.bundledUpdateAvailable)
        ? t("此版本未配置更新来源。", "No update source is configured for this build.") : "";
    const ue4ssNote = !state.ue4ss
      ? t("请先将剑星专用 SB-UE4SS 1.3 放入游戏目录，再在下方点击「安装」。",
          "Install SB-UE4SS 1.3 for Stellar Blade into the game folder first, then click Install below.")
      : (state.gameRunning && !snapshot.connected)
        ? t("游戏运行中但未连接：请确认已读档进入可操作画面、已在下方点击「安装」，且使用的是 SB-UE4SS 1.3（旧版无法生效）。",
            "Game is running without a link: load into gameplay, make sure Install was clicked below, and confirm you are using SB-UE4SS 1.3 (older builds do not work).")
        : t("需使用剑星专用 SB-UE4SS 1.3（旧版会导致进游戏后显示未连接、按键无反应）。",
            "Requires SB-UE4SS 1.3 for Stellar Blade (older builds stay offline in game).");
    const tribe = config.tribe_mode;
    const language = state.language === "en" ? "en" : "zh";
    const notices = t("游戏内提示", "In-game notices");
    const pkgVer = state.packageVersion || "";
    const parsedPkg = parseSemver(pkgVer);
    const isBeta = state.isBeta === true || Boolean(parsedPkg && parsedPkg.beta > 0);
    const channelBadge = pkgVer
      ? ` <span class="ver-chip${isBeta ? " is-beta" : ""}">${isBeta ? t("内测版", "BETA") : t("正式版", "STABLE")}</span>`
      : "";

    const changelog = Array.isArray(window.SCChangelog) ? window.SCChangelog : [];
    const activeVer = pkgVer || state.installedVersion || changelog[0]?.version || "";
    const activeEntry = changelog.find(item => item.version === activeVer) || changelog[0] || null;
    const activeBulletin = isBeta
      ? buildPreviewBulletin(activeVer, language)
      : parseNotes(activeEntry?.notes, language);
    const bulletinVer = isBeta ? activeVer : (activeEntry?.version || activeVer);

    const offer = updateCheck.offer;
    const baselineVer = pkgVer || state.installedVersion || "0.0.0";
    const hasNewerOffer = offer && compareVersions(offer.version, baselineVer) > 0;
    const offerBulletin = hasNewerOffer
      ? (parseNotes(offer.notes, language) || parseNotes(changelog.find(item => item.version === offer.version)?.notes, language))
      : null;
    const canApplyOffer = hasNewerOffer && state.gameFound && state.ue4ss && !state.gameRunning && !managing;
    const onlineStatusText = updateCheck.checking
      ? t("正在连接更新源查询最新版本…", "Checking release feeds…")
      : updateCheck.error
        ? t("暂时无法连接更新源，请稍后重试。", "Could not reach the update feed right now.")
        : hasNewerOffer
          ? t(`检测到新版本 v${offer.version}`, `New version v${offer.version} available`)
          : updateCheck.latest
            ? t(`当前已是最新版本（v${pkgVer || state.installedVersion || "—"}）`, `Up to date (v${pkgVer || state.installedVersion || "—"})`)
            : t("支持从镜像加速源与 GitHub 检测整包更新与公告", "Checks mirror feeds and GitHub Releases for full-package updates");

    const hasActiveAllies = snapshot.connected && (
      (Array.isArray(snapshot.status?.companions) && snapshot.status.companions.length > 0) ||
      Boolean(snapshot.status?.guest) ||
      (Array.isArray(snapshot.status?.guests) && snapshot.status.guests.length > 0)
    );
    const canRefreshAll = Boolean(context.canCommand?.(snapshot, "refresh_appearance")) && hasActiveAllies && !refreshBusy;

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
          <div class="row"><div><span>SB-UE4SS 1.3</span><small data-ue4ss-note>${html(ue4ssNote)}</small></div>
            <span class="val">${state.ue4ss ? t("已检测到", "Detected") : t("未检测到", "Missing")}</span></div>`, true)}
        ${card(t("模组更新与公告", "Mod updates & bulletin"), "UPDATE", `
          <div class="row"><span>${t("安装状态", "Installation")}</span><span class="val">${status}</span></div>
          <div class="row"><span>${t("随助手提供的版本", "Bundled version")}</span>
            <span class="val">${html(pkgVer || "—")}${channelBadge}</span></div>
          ${state.rollbackVersion ? `<div class="row"><span>${t("可回退版本", "Previous version")}</span>
            <span class="val">${html(state.rollbackVersion)}</span></div>` : ""}
          ${installButtons(state)}
          <div class="aux-online-bar">
            <span class="aux-online-note" data-online-status>${html(onlineStatusText)}</span>
            <button type="button" class="ghost aux-inline-btn" data-check-online ${managing || !state.updateConfigured ? "disabled" : ""}>${t("检测新版本", "Check online")}</button>
          </div>
          ${hasNewerOffer ? `<div class="aux-offer">
            <div class="aux-offer-head">
              <div><b>${t(`新版本 v${html(offer.version)} 更新公告`, `Release v${html(offer.version)} announcement`)}</b>
                ${offer.date ? `<span class="history-date">${html(shortDate(offer.date))}</span>` : ""}</div>
              <button type="button" class="ghost aux-inline-btn is-primary" data-apply-version="${html(offer.version)}" ${canApplyOffer ? "" : "disabled"}>${t(`立即更新至 v${html(offer.version)}`, `Update to v${html(offer.version)}`)}</button>
            </div>
            ${renderBulletinBody(offerBulletin)}
          </div>` : ""}
          ${installHint ? `<p class="desc">${installHint}</p>` : ""}
          <details class="aux-bulletin" data-detail="bulletin" open>
            <summary>${isBeta
              ? t(`内测版累积更新公告 · v${html(bulletinVer)}`, `Beta preview bulletin · v${html(bulletinVer)}`)
              : t(`当前版本更新公告 · v${html(bulletinVer)}`, `Release bulletin · v${html(bulletinVer)}`)}</summary>
            ${renderBulletinBody(activeBulletin)}
          </details>
          ${renderVersionHistory(state, language, managing)}`, true)}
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
          <div class="row aux-restore"><div><span>${t("禁用同伴投技", "Disable companion grab attacks")}</span>
            <small>${t("默认开启：屏蔽 Boss 同伴的处决与投技动作，避免敌方 Boss 被卡住定身；关闭后恢复原版完整连招（含投技）。", "On by default: prevents Boss companions from using synced grab finishers that can freeze enemy Bosses; turn off for unfiltered Boss AI.")}</small></div>
            <button type="button" class="sw" role="switch" data-disable-grabs aria-checked="${config.disable_grabs !== false}"
              aria-label="${t("禁用同伴投技", "Disable companion grab attacks")}"></button></div>
          <div class="row aux-restore"><div><span>${t("减弱同伴击退与硬直", "Reduce companion knockback & stagger")}</span>
            <small>${t("默认开启：降低同伴攻击将敌人大幅推远与连续打出硬直的强度，便于伊芙贴身输出并让敌人正常出招；关闭后恢复原版受击反馈。", "On by default: reduces how far companion attacks push enemies back and prevents nonstop stagger-locking so EVE stays in melee range and enemies can fight back; turn off for stock hit impact.")}</small></div>
            <button type="button" class="sw" role="switch" data-reduce-impact aria-checked="${config.reduce_impact !== false}"
              aria-label="${t("减弱同伴击退与硬直", "Reduce companion knockback & stagger")}"></button></div>
          <div class="row aux-restore"><span>${notices}</span>
            <button type="button" class="sw" role="switch" data-notices aria-checked="${config.notices}"
              aria-label="${notices}"></button></div>
          <div class="row aux-restore"><div><span>${t("外观模组同步", "Outfit mod sync")}</span>
            <small>${t("角色替换类模组会自动跟随生效；若在游戏途中切换了动态换装模组，点击即可重新载入场上同伴与友方助战角色外观。", "Character replacement mods apply automatically; if you switch dynamic outfit mods mid-session, click to reload active companions and friendly allies in place.")}</small></div>
            <button type="button" class="ghost aux-inline-btn" data-refresh-all-appearance ${canRefreshAll ? "" : "disabled"}>${t("刷新场上外观", "Refresh active")}</button></div>`, true)}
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

  function syncDiagnosticsRaw() {
    const rawDetails = root?.querySelector('[data-detail="diagnostics-raw"]');
    if (rawDetails?.open && context?.snapshot?.status) {
      const pre = rawDetails.querySelector("pre");
      if (pre) pre.textContent = JSON.stringify(context.snapshot.status, null, 2);
    }
  }

  function redraw() {
    deferredRedraw = false;
    const oldGrid = root.querySelector(".aux-grid");
    const scrollTop = oldGrid?.scrollTop ?? 0;
    const detailKey = (entry, index) => entry.dataset.detail || `${entry.className}#${index}`;
    const details = new Map(Array.from(root.querySelectorAll("details"), (entry, index) => [detailKey(entry, index), entry.open]));
    const focused = root.contains(document.activeElement) ? document.activeElement : null;
    const focusAttrs = ["data-bind", "data-clear-bind", "data-pick-pad", "data-cancel-bind",
      "data-language", "data-tribe", "data-restore", "data-pass-through",
      "data-disable-grabs", "data-reduce-impact", "data-native-ai", "data-notices", "data-operation",
      "data-check-online", "data-apply-version",
      "data-refresh-all-appearance", "data-scenario", "name", "data-reset-keys"];
    const focusAttr = focusAttrs.find(attr => focused?.hasAttribute(attr));
    const focusValue = focusAttr ? focused.getAttribute(focusAttr) : null;
    const range = focused?.name === "gamePath" ? [focused.selectionStart, focused.selectionEnd] : null;
    root.innerHTML = currentPage === "hotkeys" ? hotkeys() : settings();
    root.querySelector(".aux-grid").scrollTop = scrollTop;
    root.querySelectorAll("details").forEach((entry, index) => {
      const key = detailKey(entry, index);
      if (details.has(key)) entry.open = details.get(key);
    });
    syncDiagnosticsRaw();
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
    const picker = root.querySelector("[data-pad-picker]");
    if (picker) {
      const isGamepad = recording?.device === "gamepad";
      picker.hidden = !isGamepad;
      if (isGamepad) {
        const title = picker.querySelector("[data-pad-picker-title]");
        if (title) {
          title.textContent = t(
            `正在录制「${actionName(recording.action)}」：按下手柄按键，或直接点击下方键位`,
            `Binding ${actionName(recording.action)}: press a controller button or click one below`
          );
        }
      }
    }
  }

  function finishRecording(message = "") {
    cancelAnimationFrame(frame);
    frame = undefined;
    recording = null;
    wakeHint = false;
    bindingNote = message;
    showRecording();
  }

  function acceptBinding(name) {
    if (!recording) return;
    const { device, action } = recording;
    const keys = context.config.keys;
    const clash = findConflict(keys, device, action, name);
    if (clash) {
      const description = t(
        `${keyLabel(name)} 已用于「${actionName(clash)}」，请按其他键。`,
        `${keyLabel(name)} is assigned to ${actionName(clash)}. Press a different key or button.`
      );
      wakeHint = false;
      bindingNote = description;
      showRecording();
      return;
    }
    finishRecording();
    if (keys[device][action] !== name) {
      void context.saveConfig(config => { config.keys[device][action] = name; });
    }
  }

  function isPlayStationRawPad(pad) {
    return pad?.mapping !== "standard" && /054c|dualsense|dualshock|wireless controller/i.test(pad?.id ?? "");
  }

  function presentPads() {
    try {
      return Array.from(navigator.getGamepads?.() ?? []).filter(pad =>
        pad && pad.connected !== false && Array.isArray(pad.buttons) &&
        (pad.mapping === "standard" || pad.buttons.length >= 12)
      );
    } catch { return []; }
  }

  function buttonHeld(button, threshold = 0.6) {
    return button?.pressed === true || (typeof button?.value === "number" && button.value > threshold);
  }

  function readButtons(pad) {
    if (isPlayStationRawPad(pad)) {
      const b = pad.buttons;
      const axes = Array.isArray(pad.axes) ? pad.axes : [];
      const hat = typeof axes[9] === "number" ? axes[9] : 2;
      const hatUp = hat >= -1.05 && hat <= -0.65 || hat >= 0.90 && hat <= 1.05;
      const hatRight = hat >= -0.65 && hat <= -0.05;
      const hatDown = hat >= -0.05 && hat <= 0.35;
      const hatLeft = hat >= 0.35 && hat <= 0.90;
      return [
        buttonHeld(b[1]),
        buttonHeld(b[2]),
        buttonHeld(b[0]),
        buttonHeld(b[3]),
        buttonHeld(b[4]),
        buttonHeld(b[5]),
        buttonHeld(b[6], 0.45) || (axes.length >= 6 && typeof axes[3] === "number" && axes[3] > 0.15),
        buttonHeld(b[7], 0.45) || (axes.length >= 6 && typeof axes[4] === "number" && axes[4] > 0.15),
        buttonHeld(b[8]),
        buttonHeld(b[9]),
        buttonHeld(b[10]),
        buttonHeld(b[11]),
        buttonHeld(b[12]) || hatUp,
        buttonHeld(b[13]) || hatDown,
        buttonHeld(b[14]) || hatLeft,
        buttonHeld(b[15]) || hatRight
      ];
    }
    return padButtons.map((_, index) => {
      const threshold = index === 6 || index === 7 ? 0.45 : 0.6;
      return buttonHeld(pad.buttons[index], threshold);
    });
  }

  function readController() {
    if (!recording || recording.device !== "gamepad") return;
    const pads = presentPads();
    for (const pad of pads) {
      const before = recording.pads.get(pad.index);
      const pressed = readButtons(pad);
      recording.pads.set(pad.index, pressed);
      let index = -1;
      if (before) {
        index = pressed.findIndex((held, i) => held && !before[i]);
      } else {
        const heldIndices = pressed.reduce((acc, held, i) => (held ? (acc.push(i), acc) : acc), []);
        if (heldIndices.length === 1) index = heldIndices[0];
        else if (wakeHint) { wakeHint = false; bindingNote = ""; showRecording(); }
      }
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
    if (recording?.field === field) {
      // Steam Desktop Layout often maps R2/RT to Left Mouse Click; ignore re-clicks while listening for a controller button.
      if (recording.device === "gamepad") return;
      finishRecording();
      return;
    }
    finishRecording();
    const [device, action] = field.split(":");
    recording = { field, device, action };
    if (device === "gamepad") {
      const pads = presentPads();
      recording.pads = new Map(pads.map(pad => [pad.index, readButtons(pad)]));
      if (!pads.length) {
        wakeHint = true;
        bindingNote = t("可直接点选下方手柄键位，或按下手柄键唤醒并录制。",
          "Click a controller button below, or press a button on your controller to wake and record it.");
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
      const timeoutMs = type === "selectGame" ? 900000
        : (type === "update" || type === "applyVersion") ? 240000 : 120000;
      const response = await context.request(type, params, timeoutMs);
      if (response.ok && (type === "selectGame" || type === "setGamePath")) pathDraft = null;
      if (response.ok && (type === "applyVersion" || type === "update")) {
        updateCheck = { checking: false, latest: false, offer: null, error: null };
      }
      if (response.code === "cancelled") return;
      const message = errors[response.code] ?? completed[response.code] ?? (response.ok ? completed[type] : null);
      context.notify(message ? t(...message) : t("操作未完成，请查看诊断。", "The operation did not complete. Check diagnostics."));
    } catch {
      context.notify(t(...errors.io_error));
    } finally {
      operation = null;
      if (currentPage === "settings" && !root.hidden) redraw();
    }
  }

  async function checkOnlineUpdates() {
    if (operation || updateCheck.checking) return;
    updateCheck = { checking: true, latest: false, offer: null, error: null };
    redraw();
    try {
      const response = await context.request("checkUpdate", {}, 45000);
      if (response.ok) {
        const offer = response.data?.offer ?? null;
        const latest = Boolean(response.data?.latest);
        updateCheck = { checking: false, latest, offer, error: null };
        if (offer && !latest) {
          context.notify(t(`发现新版本 v${offer.version}，可在下方查看更新公告。`, `Version v${offer.version} is available. Read the announcement below.`));
        } else {
          context.notify(t(...errors.up_to_date));
        }
      } else {
        updateCheck = { checking: false, latest: false, offer: null, error: response.code || "update_failed" };
        context.notify(t(...(errors[response.code] ?? errors.update_failed)));
      }
    } catch {
      updateCheck = { checking: false, latest: false, offer: null, error: "io_error" };
      context.notify(t(...errors.io_error));
    } finally {
      if (currentPage === "settings" && !root.hidden) redraw();
    }
  }

  async function refreshAllAppearances() {
    if (refreshBusy || !context.command) return;
    refreshBusy = true;
    redraw();
    try {
      await context.command("refresh_appearance", {}, {
        batch: true,
        success: () => t("场上同伴外观已刷新。", "Companion appearances refreshed.")
      });
    } finally {
      refreshBusy = false;
      if (currentPage === "settings" && !root.hidden) redraw();
    }
  }

  function onClick(event) {
    const button = event.target.closest("button");
    if (!button || button.disabled) return;
    const data = button.dataset;
    if (data.bind) startRecording(data.bind);
    else if (data.pickPad) {
      if (recording?.device === "gamepad") acceptBinding(data.pickPad);
    } else if (data.cancelBind !== undefined) {
      finishRecording(t("已取消录制。", "Recording canceled."));
    } else if (data.clearBind) {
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
    else if (data.checkOnline !== undefined) void checkOnlineUpdates();
    else if (data.applyVersion) void manage("applyVersion", { version: data.applyVersion });
    else if (data.refreshAllAppearance !== undefined) void refreshAllAppearances();
    else if (data.tribe && data.tribe !== context.config.tribe_mode) {
      void context.saveConfig(config => { config.tribe_mode = data.tribe; });
    } else if (data.restore !== undefined) {
      void context.saveConfig(config => { config.restore_squad = !config.restore_squad; });
    } else if (data.passThrough !== undefined) {
      void context.saveConfig(config => { config.pass_through = !config.pass_through; });
    } else if (data.disableGrabs !== undefined) {
      void context.saveConfig(config => {
        const next = config.disable_grabs === false;
        config.disable_grabs = next;
        if (!next) config.native_ai = true;
      });
    } else if (data.reduceImpact !== undefined) {
      void context.saveConfig(config => { config.reduce_impact = config.reduce_impact === false; });
    } else if (data.nativeAi !== undefined) {
      void context.saveConfig(config => { config.native_ai = config.native_ai === false; });
    } else if (data.notices !== undefined) {
      void context.saveConfig(config => { config.notices = !config.notices; });
    } else if (data.language && data.language !== context.snapshot.settings?.language) {
      void context.setLanguage(data.language);
    } else if (data.scenario) window.SCMock?.setScenario(data.scenario);
  }

  function flushDeferredRedraw() {
    if (deferredRedraw && !composing && !pointerActive && (currentPage === "hotkeys" || currentPage === "settings") && !root?.hidden) {
      redraw();
    }
  }

  function render(page, nextContext) {
    context = nextContext;
    if (!root) {
      root = document.querySelector("#aux-page");
      root.addEventListener("click", onClick);
      root.addEventListener("toggle", event => {
        if (event.target?.dataset?.detail === "diagnostics-raw") syncDiagnosticsRaw();
      }, true);
      root.addEventListener("compositionstart", () => { composing = true; });
      root.addEventListener("compositionend", () => { composing = false; flushDeferredRedraw(); });
      root.addEventListener("pointerdown", () => { pointerActive = true; });
      window.addEventListener("pointerup", () => { if (pointerActive) { pointerActive = false; setTimeout(flushDeferredRedraw, 0); } });
      window.addEventListener("pointercancel", () => { if (pointerActive) { pointerActive = false; flushDeferredRedraw(); } });
      window.addEventListener("blur", () => {
        if (composing || pointerActive) { composing = false; pointerActive = false; flushDeferredRedraw(); }
      });
      document.addEventListener("visibilitychange", () => {
        if (document.hidden) {
          finishRecording();
          if (composing || pointerActive) { composing = false; pointerActive = false; flushDeferredRedraw(); }
        }
      });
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
      composing = false;
      pointerActive = false;
      deferredRedraw = false;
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
          snapshot.status?.companions?.length, Boolean(snapshot.status?.guest), snapshot.status?.guests?.length,
          updateCheck, refreshBusy,
          config.tribe_mode, config.restore_squad, config.pass_through,
          config.disable_grabs, config.reduce_impact, config.native_ai, config.notices]);
      if (key !== renderedKey) {
        const animate = renderedKey === undefined;
        renderedKey = key;
        if (!animate && (composing || pointerActive)) {
          deferredRedraw = true;
        } else {
          redraw();
          if (animate) root.querySelector(".aux-grid").classList.add("swap");
        }
      } else {
        syncDiagnosticsRaw();
      }
    }
  }

  window.SCPages = { render, keyLabel };
})();
