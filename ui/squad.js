/* Renders the squad rail and per-companion settings from the v2 state. */
(() => {
  const units = [
    {id: "raven", name: "渡鸦", english: "Raven", code: "UNIT-01", color: "violet",
      portrait: "icon_npc_raven.webp", forms: ["human", "beast"]},
    {id: "tachy", name: "迅驰", english: "Tachy", code: "UNIT-02", color: "teal",
      portrait: "icon_npc_tachynpc.webp", forms: ["human", "infected"]},
    {id: "scarlet", name: "红莲", english: "Scarlet", code: "UNIT-03", color: "rose",
      portrait: "icon_npc_scarlet.webp", forms: ["boss"]},
  ];
  const formText = {
    human: ["人形", "Human"], beast: ["兽形", "Beast"], infected: ["感染形态", "Infected"],
    boss: ["战斗形态", "Combat form"],
  };
  const formDesc = {
    raven: {
      human: ["人形 Boss 招式，近战高机动。", "A fast melee fighter with her human-form moves."],
      beast: ["兽形孽奇拔 Boss 招式，突袭与范围斩击。", "Beast-form Boss moveset with rush combos and area slashes."],
    },
    tachy: {
      human: ["第七空降小队队长，刀剑连击。", "Leader of the 7th Airborne Squad. Chains sword attacks."],
      infected: ["感染形态 Boss 招式，重斩连击与突进斩。", "Infected-form Boss moveset with heavy slashes and dash attacks."],
    },
    scarlet: {boss: ["NIKKE 联动角色，需要 DLC。", "Scarlet requires the NIKKE DLC."]},
  };
  const stanceDesc = {
    assist: ["附近一有敌人就主动上。", "Engages nearby enemies on sight."],
    retaliate: ["伊芙进入战斗后才出手。", "Joins in when EVE enters combat."],
    passive: ["只跟随，不参与战斗。", "Follows EVE and stays out of combat."],
  };
  const states = {
    following: ["跟随", "FOLLOWING"], idle: ["停留", "IDLE"], fighting: ["战斗", "FIGHTING"],
    hidden: ["暂离", "AWAY"], spawning: ["召唤中", "SUMMONING"], lost: ["掉队", "REGROUPING"],
    regrouping: ["归队中", "REGROUPING"], down: ["倒下", "DOWN"], holding: ["待命", "HOLDING"],
    standby: ["待命", "STANDBY"], offline: ["未连接", "OFFLINE"], locked: ["DLC 待确认", "CHECK DLC"],
  };
  const ranges = {
    regen_rate: [1, 10, "%"], revive_delay: [5, 60, "s"], damage: [50, 200, "%"], taken: [30, 150, "%"],
  };
  const activeStates = new Set(["following", "idle", "fighting", "hidden", "holding", "regrouping"]);
  const $ = selector => document.querySelector(selector);
  const portrait = unit => `portraits/${unit.portrait}`;
  const escape = value => String(value ?? "").replace(/[&<>"']/g, char =>
    ({"&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;"})[char]);
  const featureFor = (features, id) => features?.companions?.find?.(entry => entry?.id === id);
  const formattedDistance = actor => Number.isFinite(actor?.distance) ? `${(actor.distance / 100).toFixed(1)} m` : "";

  function create(api) {
    let selected = "tachy";
    let railLanguage, structure, headStructure, liveStructure, lastFeatures;
    const sliderSaves = new Map();
    let batchPending = false;
    const scenes = {raven: "daily", tachy: "daily", scarlet: "daily"};
    const pending = new Map();
    const grid = $("#grid");

    const t = (zh, en) => api.t(zh, en);
    const tr = pair => t(...pair);
    const name = unit => t(unit.name, unit.english);
    const current = () => units.find(unit => unit.id === selected);
    const key = value => window.SCPages?.keyLabel(value) ?? value;

    function indicator(snapshot, id) {
      const status = snapshot.connected ? snapshot.status : null;
      const actor = status?.companions?.find?.(entry => entry?.id === id);
      const locked = featureFor(status?.features, id)?.state === "unavailable";
      const state = !snapshot.connected ? "offline" :
        Object.hasOwn(states, actor?.state) ? actor.state : locked ? "locked" : "standby";
      const active = activeStates.has(state);
      const holding = state === "holding" || actor?.holding === true;
      const command = active || state === "lost" || state === "down" ? "dismiss" : "summon";
      return {actor, locked, state, active, holding, command, distance: formattedDistance(actor)};
    }

    function downText(actor) {
      const remaining = actor?.reviveRemaining;
      return Number.isInteger(remaining) && remaining >= 0
        ? t(`倒下，${remaining} 秒后归队`, `Down, rejoins in ${remaining}s`)
        : tr(states.down);
    }

    const canCommand = api.canCommand;

    function renderRail(snapshot, config) {
      if (railLanguage !== api.language()) {
        railLanguage = api.language();
        $("#units").setAttribute("aria-label", t("小队同伴", "Squad companions"));
        $("#units").innerHTML = units.map(unit => `
          <div class="unit" data-id="${unit.id}" style="--c:var(--${unit.color});cursor:pointer">
            <button class="unit-select" type="button" data-select="${unit.id}" aria-label="${name(unit)}"></button>
            <img src="${portrait(unit)}" alt="">
            <div class="who"><b>${name(unit)}</b><small><em></em><span></span></small><span class="state"></span></div>
            <div class="unit-actions">
              <button class="toggle" type="button" data-t="${unit.id}"><span class="action-label"></span><span class="bar" aria-hidden="true"></span></button>
              <button class="ghost" type="button" data-hold="${unit.id}"></button>
            </div>
          </div>`).join("");
      }
      let count = 0;
      let heldCount = 0;
      for (const unit of units) {
        const view = indicator(snapshot, unit.id);
        if (view.active) count++;
        if (view.active && view.holding) heldCount++;
        const row = $(`[data-id="${unit.id}"]`);
        const choice = unit.id === selected;
        row.setAttribute("aria-selected", choice);
        row.dataset.on = view.active ? "1" : "0";
        row.dataset.lock = view.locked ? "1" : "0";
        row.querySelector(".unit-select").setAttribute("aria-pressed", choice);
        const kb = config.keys.keyboard;
        const gp = config.keys.gamepad;
        const kbBound = kb[unit.id] && kb[unit.id].toLowerCase() !== "none";
        const gpBound = gp[unit.id] && gp[unit.id].toLowerCase() !== "none";
        row.querySelector("em").textContent = kbBound ? key(kb[unit.id]) : "—";
        row.querySelector(".who small span").textContent = gpBound ? `· ${key(gp.modifier)}+${key(gp[unit.id])}` : "";

        const label = row.querySelector(".state");
        const stateText = view.state === "down" ? downText(view.actor) :
          (view.state === "holding" ? tr(states.holding) : states[view.state][1]) +
          (view.active && view.distance ? ` · ${view.distance}` : "");
        if (label.textContent !== stateText) label.textContent = stateText;
        if (label.dataset.state !== view.state) {
          label.dataset.state = view.state;
          label.classList.remove("swap-state");
          void label.offsetWidth;
          label.classList.add("swap-state");
        }
        const cmd = view.command;
        const action = row.querySelector(".toggle");
        const actionLabel = cmd === "dismiss" ? t("解散", "Dismiss") :
          view.locked ? t("重新检查 DLC", "Retry DLC") : t("召唤", "Summon");
        action.querySelector(".action-label").textContent = actionLabel;
        action.setAttribute("aria-label", t(`${actionLabel}${name(unit)}`, `${actionLabel} ${name(unit)}`));
        const awaiting = pending.get(unit.id);
        const activePending = awaiting?.field === "active";
        action.classList.toggle("busy", activePending && awaiting.waiting);
        action.disabled = !canCommand(snapshot, cmd) || view.state === "spawning" ||
          !!awaiting || batchPending;
        action.setAttribute("aria-busy", activePending);
        const hold = row.querySelector("[data-hold]");
        const holdLabel = view.holding ? t("跟随", "Follow") : t("待命", "Hold");
        hold.textContent = holdLabel;
        hold.setAttribute("aria-label", t(`${name(unit)}${holdLabel}`, `${holdLabel} ${name(unit)}`));
        hold.disabled = !canCommand(snapshot, "hold") || !view.active || view.locked || !!awaiting || batchPending;
        hold.setAttribute("aria-busy", awaiting?.field === "holding");
      }
      $("#count").textContent = `${count} / ${units.length} ACTIVE`;
      const groupLabels = {
        summon_all: t("全体召唤", "Summon all"), recall_all: t("全体召回", "Recall all"),
        dismiss_all: t("全体解散", "Dismiss all"),
        hold: count > 0 && heldCount === count ? t("全体跟随", "Follow all") : t("全体待命", "Hold all"),
      };
      for (const button of document.querySelectorAll("[data-all]")) {
        const cmd = button.dataset.all;
        button.textContent = groupLabels[cmd];
        button.disabled = !canCommand(snapshot, cmd) || batchPending || pending.size > 0 || (cmd === "hold" && count === 0);
      }
      const kbd = value => `<kbd>${escape(key(value))}</kbd>`;
      const boundKeys = units.map(unit => config.keys.keyboard[unit.id]).filter(v => v && v.toLowerCase() !== "none");
      const keyList = boundKeys.length ? boundKeys.map(kbd).join(" ") : kbd("None");
      const mod = kbd(config.keys.gamepad.modifier);
      const controls = units.every(unit => String(config.keys.gamepad[unit.id] || "").startsWith("Gamepad_DPad_")) ? "十字键" : "对应键";
      const hostSettings = snapshot.settings;
      let squadHintZh, squadHintEn;
      if (snapshot.connected) {
        squadHintZh = `游戏里直接按 ${keyList} 召唤或解散，手柄按住 ${mod} 再按${controls}。这里的设置会立刻同步到游戏。`;
        squadHintEn = `Press ${keyList} in game to summon or dismiss. On a controller, hold ${mod} and press the assigned button. Settings sync to the game.`;
      } else if (hostSettings?.gameFound === false) {
        squadHintZh = "请先在「设置」页选择《剑星》安装目录，确认已装好 SB-UE4SS 1.3 后点击「安装」。";
        squadHintEn = "Open Settings, choose your Stellar Blade folder, confirm SB-UE4SS 1.3 is installed, and click Install.";
      } else if (hostSettings?.ue4ss === false) {
        squadHintZh = "未检测到前置组件：请先在游戏目录安装剑星专用 SB-UE4SS 1.3，再在「设置」页点击「安装」。";
        squadHintEn = "SB-UE4SS 1.3 not detected: install SB-UE4SS 1.3 in the game folder first, then click Install in Settings.";
      } else if (hostSettings?.installed === false) {
        squadHintZh = "同伴模组尚未安装：请先退出游戏，在「设置」页点击「安装」后再启动游戏。";
        squadHintEn = "Mod not installed yet: close the game, click Install in Settings, then launch Stellar Blade.";
      } else if (hostSettings?.gameRunning === true) {
        squadHintZh = "游戏已运行但尚未连上：请先读档进入可操作画面；若仍无反应，请确认已安装 SB-UE4SS 1.3 并在「设置」页完成安装。";
        squadHintEn = "Game is running without a link: load into gameplay first. If it stays offline, confirm SB-UE4SS 1.3 is installed and Install was clicked in Settings.";
      } else {
        squadHintZh = `游戏里直接按 ${keyList} 召唤或解散，手柄按住 ${mod} 再按${controls}。若进游戏读档后仍显示未连接，请确认已装好 SB-UE4SS 1.3 且已在「设置」页点击「安装」。`;
        squadHintEn = `Press ${keyList} in game to summon or dismiss. On a controller, hold ${mod} and press the assigned button. If it stays offline in game, confirm SB-UE4SS 1.3 is installed and Install was clicked in Settings.`;
      }
      $("#squad-hint").innerHTML = t(squadHintZh, squadHintEn);
      const perf = snapshot.connected && snapshot.status?.perf?.last10s;
      $("#ms").textContent = Number.isFinite(perf?.pump?.avg) ? `${perf.pump.avg.toFixed(2)} ms` : "—";
      $("#frame").textContent = Number.isFinite(perf?.frameGap?.avg) ? `${perf.frameGap.avg.toFixed(1)} ms` : "—";
    }

    function supportBadge(supported) {
      return supported ? "" : ` <span class="soon">${t("即将支持", "Coming soon")}</span>`;
    }
    function card(title, sub, body, wide = false, supported = true) {
      return `<section class="card${wide ? " wide" : ""}"><h4><span>${title}${supportBadge(supported)}
        </span><small>${sub}</small></h4>${body}</section>`;
    }
    function seg(field, aria, choices) {
      return `<div class="seg" role="group" aria-label="${aria}" data-seg="${field}">${choices.map(([value, label]) =>
        `<button type="button" data-value="${value}" aria-pressed="false">${label}</button>`).join("")}</div>`;
    }
    function row(title, help, control, field, supported = true) {
      return `<div class="row"><div><label${field ? ` for="setting-${field}"` : ""}>${title}</label>${supportBadge(supported)}${
        help ? `<small>${help}</small>` : ""}</div>${control}</div>`;
    }
    function sw(field, title, enabled = true) {
      return `<button type="button" class="sw" role="switch" data-sw="${field}" id="setting-${field}"
        aria-label="${title}" aria-checked="false"${enabled ? "" : " disabled"}></button>`;
    }
    function slider(field, enabled) {
      const [min, max] = ranges[field];
      return `<div class="slider"><input type="range" id="setting-${field}" data-range="${field}"
        min="${min}" max="${max}"${enabled ? "" : " disabled"}><span class="val"></span></div>`;
    }
    function updateSlider(input, value) {
      const [min, max, suffix] = ranges[input.dataset.range];
      input.value = value;
      input.style.setProperty("--p", `${(value - min) / (max - min) * 100}%`);
      input.nextElementSibling.textContent = `${value}${suffix}`;
    }

    function renderDetail(snapshot, config, animate) {
      const unit = current();
      const settings = config.companions[unit.id];
      const view = indicator(snapshot, unit.id);
      // Keep the last report while the game is offline; before any report, assume the shipped runtime.
      const live = snapshot.connected ? snapshot.status?.features : undefined;
      if (live) lastFeatures = live;
      const features = live ?? lastFeatures;
      const supports = flag => features ? flag === true : true;
      const advertised = featureFor(features, unit.id)?.forms ?? view.actor?.forms;
      const knownForms = new Set(advertised?.map?.(form => typeof form === "string" ? form : form?.form) ?? []);
      const choices = knownForms.size ? unit.forms.filter(form => knownForms.has(form) || form === settings.form) : unit.forms;
      const scene = scenes[unit.id];
      const regenSupported = supports(features?.survival?.regen);
      const regenRateSupported = supports(features?.survival?.regen_rate);
      const reviveSupported = supports(features?.survival?.revive);
      const reviveDelaySupported = supports(features?.survival?.revive_delay);
      const dailyScalingSupported = supports(features?.scaling?.daily);
      const scaling = scene === "daily" && dailyScalingSupported;
      const headKey = JSON.stringify([unit.id, api.language()]);
      if (headKey !== headStructure) {
        headStructure = headKey;
        $("#detail").style.setProperty("--c", `var(--${unit.color})`);
        $("#head").innerHTML = `<img src="${portrait(unit)}" alt="">
          <div><div class="code"></div>
          <h1 class="name">${name(unit)}${api.language() === "en" ? "" : `<span>${unit.english.toUpperCase()}</span>`}</h1>
          <div class="live"></div></div>
          <button type="button" class="ghost reset">${t("恢复默认", "Reset to defaults")}</button>`;
        liveStructure = null;
      }
      const liveKey = JSON.stringify([unit.id, view.state, view.distance, view.actor?.healthPercent,
        view.actor?.form, view.actor?.reviveRemaining, settings.form]);
      if (liveKey !== liveStructure) {
        liveStructure = liveKey;
        $("#head .code").textContent = `${unit.code} · ${states[view.state][1]}`;
        const health = view.actor?.healthPercent;
        const actual = view.actor?.form;
        $("#head .live").innerHTML = view.active ? [
          view.distance ? `<span>${t("距离", "Distance")} <b>${view.distance}</b></span>` : "",
          Number.isFinite(health) ? `<span>${t("生命", "Health")} <b>${Math.round(health)}%</b></span>` : "",
          `<span>${t("状态", "Status")} <b>${tr(states[view.state])}</b></span>`,
          actual !== settings.form && Object.hasOwn(formText, actual) ?
            `<span>${t("当前形态", "Current form")} <b>${tr(formText[actual])}</b></span>` : "",
        ].join("") : view.state === "down" ? `<span><b>${downText(view.actor)}</b></span>` :
          `<span>${t("未在场 · 设置会在下次召唤时生效", "Away · settings apply on the next summon")}</span>`;
      }

      const structureKey = JSON.stringify([unit.id, api.language(), regenSupported, regenRateSupported,
        reviveSupported, reviveDelaySupported, dailyScalingSupported, scaling, choices]);
      if (structure !== structureKey) {
        structure = structureKey;
        const form = t("形态", "Form");
        const stance = t("战斗指令", "Combat stance");
        const follow = t("跟随距离", "Follow distance");
        const sprint = t("冲刺追赶", "Sprint to catch up");
        const regroup = t("掉队自动归位", "Regroup automatically");
        const regen = t("持续回血", "Continuous healing");
        const revive = t("倒下后自动归队", "Rejoin after defeat");
        const hideHat = t("摘下斗笠", "Hide bamboo hat");
        const appearanceCard = unit.id === "scarlet" ? card(t("外观", "Appearance"), "APPEARANCE",
          row(hideHat, t(
            "默认关闭以保留外部外观替换模组原貌；开启后隐藏斗笠与毛领并显示完整长发，在场时可即时切换",
            "Off by default to keep external outfit replacer mods intact; hides her hat and fur trim live while keeping her full hair"
          ), sw("hide_hat", hideHat), "hide_hat") +
          row(t("外观模组同步", "Outfit mod sync"), t(
            "中途切换动态换装模组后重新载入红莲外观",
            "Reload Scarlet's model in place after switching outfit mods"
          ), `<button type="button" class="ghost aux-inline-btn" data-refresh-appearance="scarlet">${t("刷新外观", "Refresh")}</button>`),
          true) : "";
        grid.innerHTML =
          card(form, "FORM", seg("form", form, choices.map(value => [value, tr(formText[value])])) +
            '<p class="desc" data-desc="form"></p>') +
          card(stance, "STANCE", seg("stance", stance, [
            ["assist", t("主动助战", "Assist")], ["retaliate", t("跟随反击", "Retaliate")],
            ["passive", t("只跟随", "Follow only")],
          ]) + '<p class="desc" data-desc="stance"></p>') +
          appearanceCard +
          card(t("跟随", "Follow"), "FOLLOW",
            row(follow, "", seg("follow", follow, [["near", t("近", "Near")], ["mid", t("中", "Mid")], ["far", t("远", "Far")]])) +
            row(sprint, t("落后 9 米以上时冲刺跟上", "Sprints when more than 9 m behind"), sw("sprint", sprint), "sprint") +
            row(regroup, t("太远或被卡住时，在镜头外回到你身边", "Returns off camera if too far away or stuck"), sw("regroup", regroup), "regroup")) +
          card(t("生存", "Survival"), "SURVIVAL",
            row(regen, "", sw("regen", regen, regenSupported), "regen", regenSupported) +
            row(t("回复速度", "Healing rate"), t("每秒恢复最大生命的百分比", "Percent of maximum health restored per second"),
              slider("regen_rate", regenRateSupported), "regen_rate", regenRateSupported) +
            row(revive, t("倒下一段时间后重新出现", "Returns a short time after defeat"), sw("revive", revive, reviveSupported), "revive", reviveSupported) +
            row(t("归队等待", "Rejoin delay"), "", slider("revive_delay", reviveDelaySupported), "revive_delay", reviveDelaySupported)) +
          card(t("数值", "Stats"), "BY SCENE", `<div class="scene" role="group" aria-label="${t("战斗场景", "Combat scene")}">
              <button type="button" data-scene="daily" aria-pressed="false">${t("日常", "Daily")}${supportBadge(dailyScalingSupported)}</button>
              <button type="button" data-scene="boss" aria-pressed="false">${t("BOSS 战", "Boss fight")}${supportBadge(false)}</button></div>` +
            row(t("伤害", "Damage"), t("相对原版", "Relative to base damage"), slider("damage", scaling), "damage") +
            row(t("承受伤害", "Damage taken"), t("越低越耐打", "Lower values reduce damage taken"), slider("taken", scaling), "taken"), true);
      }

      const passive = view.actor?.form === settings.form && !view.actor?.auditPending &&
        view.actor?.stance === "passive" && settings.stance !== "passive";
      for (const button of grid.querySelectorAll("[data-seg] button")) {
        const field = button.parentElement.dataset.seg;
        const value = field === "stance" && passive ? "passive" : settings[field];
        button.setAttribute("aria-pressed", value === button.dataset.value);
        if (field === "stance") button.disabled = passive && button.dataset.value !== "passive";
      }
      for (const button of grid.querySelectorAll("[data-scene]")) button.setAttribute("aria-pressed", button.dataset.scene === scene);
      grid.querySelector('[data-desc="form"]').textContent = tr(formDesc[unit.id][settings.form] ?? formDesc[unit.id][unit.forms[0]]);
      grid.querySelector('[data-desc="stance"]').textContent = tr(stanceDesc[passive ? "passive" : settings.stance] ?? stanceDesc.retaliate);

      const controls = {...settings, ...settings.survival, ...settings.scaling[scene]};
      for (const button of grid.querySelectorAll("[data-sw]")) button.setAttribute("aria-checked", controls[button.dataset.sw]);
      const refreshBtn = grid.querySelector("[data-refresh-appearance]");
      if (refreshBtn) {
        refreshBtn.disabled = !canCommand(snapshot, "refresh_appearance") || !view.active || view.locked ||
          !!pending.get(unit.id) || batchPending;
      }
      for (const input of grid.querySelectorAll("[data-range]")) {
        if (document.activeElement !== input) updateSlider(input, controls[input.dataset.range]);
      }
      if (animate) {
        grid.classList.remove("swap");
        void grid.offsetWidth;
        grid.classList.add("swap");
        grid.scrollTop = 0;
      }
    }

    function render(animate = false) {
      const snap = api.snapshot();
      const config = api.config();
      for (const [id, awaiting] of pending) {
        if (!awaiting.waiting && (!snap.connected || snap.status?.session !== awaiting.session ||
          indicator(snap, id)[awaiting.field] === awaiting.value)) pending.delete(id);
      }
      renderRail(snap, config);
      renderDetail(snap, config, animate);
    }

    async function toggle(id, hold = false) {
      const snap = api.snapshot();
      const unit = units.find(entry => entry.id === id);
      const view = indicator(snap, id);
      const cmd = hold ? "hold" : view.command;
      const field = hold ? "holding" : "active";
      const value = hold ? !view.holding : cmd === "summon";
      const awaiting = {waiting: true, field, value, session: snap.status?.session};
      pending.set(id, awaiting);
      render();
      try {
        const result = await api.command(cmd, {id}, {
          success: receipt => hold ? heldMessage(unit, receipt.data?.holding ?? value) :
            cmd === "summon" ? t(`${name(unit)}已召唤`, `${name(unit)} summoned.`) :
              t(`${name(unit)}已离队`, `${name(unit)} dismissed.`),
        });
        awaiting.waiting = false;
        if (hold && typeof result.data?.holding === "boolean") awaiting.value = result.data.holding;
        if (!result.ok) pending.delete(id);
        else setTimeout(() => {
          if (pending.get(id) === awaiting) {
            pending.delete(id);
            render();
          }
        }, 1200);
      } catch {
        pending.delete(id);
      } finally {
        render();
      }
    }

    function heldMessage(unit, holding) {
      const label = unit ? name(unit) : t("小队", "Squad");
      return holding ? t(`${label}已待命`, `${label} holding position.`) :
        t(`${label}已跟随`, `${label} following EVE.`);
    }

    async function bulk(cmd) {
      batchPending = true;
      const snap = api.snapshot();
      const holding = cmd === "hold" && units.some(unit => {
        const view = indicator(snap, unit.id);
        return view.active && !view.holding;
      });
      render();
      const success = {
        summon_all: () => t("小队已召唤", "Squad summoned."),
        recall_all: () => t("小队已召回", "Squad recalled."),
        dismiss_all: () => t("小队已解散", "Squad dismissed."),
        hold: receipt => heldMessage(null, receipt.data?.holding ?? holding),
      };
      try {
        await api.command(cmd, {}, {success: success[cmd], batch: true});
      } finally {
        batchPending = false;
        render();
      }
    }

    async function refreshAppearance(id) {
      const snap = api.snapshot();
      const unit = units.find(entry => entry.id === id);
      const awaiting = {waiting: true, field: "appearance", value: true, session: snap.status?.session};
      pending.set(id, awaiting);
      render();
      try {
        await api.command("refresh_appearance", {id}, {
          success: () => t(`${name(unit)}外观已刷新`, `${name(unit)} appearance refreshed.`),
        });
      } finally {
        pending.delete(id);
        render();
      }
    }

    function choose(id) {
      if (id === selected) return;
      selected = id;
      render(true);
    }

    $("#squad-page").addEventListener("click", event => {
      const target = event.target.closest("button");
      if (target?.disabled) return;
      if (target?.hasAttribute("data-t")) { void toggle(target.dataset.t); return; }
      if (target?.hasAttribute("data-hold")) { void toggle(target.dataset.hold, true); return; }
      if (target?.hasAttribute("data-all")) { void bulk(target.dataset.all); return; }
      if (target?.hasAttribute("data-refresh-appearance")) { void refreshAppearance(target.dataset.refreshAppearance); return; }
      const rowId = event.target.closest(".unit")?.dataset.id;
      if (rowId) { choose(rowId); return; }
      if (!target) return;
      const id = selected;
      if (target.matches(".reset")) {
        for (const [slot, timer] of sliderSaves) {
          if (slot.startsWith(`${id}|`)) {
            clearTimeout(timer);
            sliderSaves.delete(slot);
          }
        }
        scenes[id] = "daily";
        void api.saveConfig(config => { config.companions[id] = window.SCConfig.companion(id); });
      } else if (target.matches("[data-scene]")) {
        scenes[id] = target.dataset.scene;
        render();
      } else if (target.matches("[data-value]")) {
        const field = target.parentElement.dataset.seg;
        const value = target.dataset.value;
        if (value !== api.config().companions[id][field]) {
          void api.saveConfig(config => { config.companions[id][field] = value; });
        }
      } else if (target.matches("[data-sw]")) {
        const field = target.dataset.sw;
        void api.saveConfig(config => {
          const unit = config.companions[id];
          const section = ["regen", "revive"].includes(field) ? unit.survival : unit;
          section[field] = !section[field];
        });
      }
    });
    grid.addEventListener("input", event => {
      if (event.target.matches("[data-range]")) updateSlider(event.target, Number(event.target.value));
    });
    grid.addEventListener("change", event => {
      const input = event.target;
      if (!input.matches("[data-range]") || input.disabled) return;
      const field = input.dataset.range;
      const id = selected;
      const scene = scenes[id];
      const value = Number(input.value);
      // Arrow keys fire change on every step; save once the value settles.
      const slot = `${id}|${scene}|${field}`;
      clearTimeout(sliderSaves.get(slot));
      sliderSaves.set(slot, setTimeout(() => {
        sliderSaves.delete(slot);
        void api.saveConfig(config => {
          const unit = config.companions[id];
          const section = ["regen_rate", "revive_delay"].includes(field) ? unit.survival : unit.scaling[scene];
          section[field] = value;
        });
      }, 300));
    });
    $("#units").addEventListener("keydown", event => {
      if (!["ArrowDown", "ArrowUp"].includes(event.key) || !event.target.matches(".unit-select")) return;
      event.preventDefault();
      const index = units.findIndex(unit => unit.id === event.target.dataset.select);
      const next = units[(index + (event.key === "ArrowDown" ? 1 : units.length - 1)) % units.length];
      choose(next.id);
      $(`[data-select="${next.id}"]`).focus();
    });

    return {render};
  }

  window.SCSquad = {create};
})();
