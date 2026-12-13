/* Shows the offline Codex and the guests reported in the current game snapshot. */
(() => {
  const sections = {
    all: ["全部", "All"], npc: ["人物", "People"], monster: ["怪物", "Monsters"], boss: ["Boss", "Boss"],
  };
  const roles = {
    ally: ["友方助战", "Ally"], enemy: ["召唤为敌人", "Enemy"], wild: ["野生原生", "Wild"],
  };
  const states = {
    spawning: ["召唤中", "Summoning"], following: ["跟随", "Following"], idle: ["停留", "Idle"],
    hidden: ["暂离", "Away"], regrouping: ["归队中", "Regrouping"], fighting: ["战斗中", "Fighting"],
    lost: ["掉队", "Regrouping"], holding: ["待命", "Holding"], down: ["倒下", "Down"],
  };
  const followOnly = ["只跟随", "Follow only"];
  const cards = window.SCCodexData;
  const byRow = new Map();
  const searchNames = new Map();
  const searchVariants = new Map();
  for (const card of cards) {
    searchNames.set(card, `${card.labels.zh}\n${card.labels.en}`.toLowerCase());
    for (const variant of card.variants) {
      byRow.set(variant.row, {card, variant});
      searchVariants.set(variant, `${variant.labels.zh}\n${variant.labels.en}\n${variant.row}`.toLowerCase());
    }
  }

  function html(value) {
    return String(value ?? "").replace(/[&<>"']/g, char => ({
      "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;",
    })[char]);
  }

  function guestList(snap) {
    if (!snap.connected) return [];
    const list = snap.status?.guests;
    if (Array.isArray(list) && list.length) return list.filter(item => item?.row);
    const single = snap.status?.guest;
    return single?.row ? [single] : [];
  }

  function create(api) {
    const $ = selector => document.querySelector(selector);
    const grid = $("#codex-grid");
    const title = $("#codex-page h1");
    const search = $("#codex-search");
    const filters = $("#codex-filters");
    const roleGroup = $("#codex-roles");
    const clearButton = $("#codex-clear");
    const offlineHint = $("#codex-offline-hint");
    const empty = $("#codex-empty");
    const template = $("#codex-card");
    const squadRow = $("#squad-guest");
    const squadExtra = $("#squad-guests-extra");
    const squadName = squadRow.querySelector("b");
    const squadState = squadRow.querySelector(".state");
    const squadDismiss = squadRow.querySelector("[data-dismiss-guest]");
    const squadMode = squadRow.querySelector(".guest-combat");
    const squadModes = [...squadMode.querySelectorAll("button")];
    const squadCombatNote = squadRow.querySelector(".guest-combat-note");
    const {t, canCommand} = api;
    const views = new Map();
    const choices = new Map();
    let shown = false;
    let section = "all";
    let summonRole = "ally";
    let locale, actionKey, pending, guestRow, extraKey;
    let activeGuests = [];
    let results = [], painted = 0;
    const pageSize = 36;
    const numberFormats = {en: new Intl.NumberFormat("en"), zh: new Intl.NumberFormat("zh-CN")};

    const name = card => t(card.labels.zh, card.labels.en);
    const guestName = row => {
      const entry = byRow.get(row);
      return entry ? name(entry.card) : row;
    };

    function findActiveByRow(row) {
      return activeGuests.find(item => item.row === row);
    }

    function updateVariant(card, view) {
      const choice = choices.get(card);
      const variant = view.variants.includes(choice) ? choice : view.variants[0];
      view.variant = variant;
      view.select.value = variant.row;
      view.section.textContent = t(...sections[variant.section]);
      const portrait = variant.portrait ?? card.portrait;
      view.image.hidden = !portrait;
      if (portrait) view.image.setAttribute("src", portrait);
      else view.image.removeAttribute("src");
      const hp = numberFormats[api.language()].format(variant.maxHP);
      view.hp.textContent = t(`最大生命 ${hp}`, `Max health ${hp}`);
    }

    function updateAction(card, view, snap) {
      if (!view.variant) return;
      const isAlly = summonRole === "ally";
      const activeMatch = isAlly ? findActiveByRow(view.variant.row) : undefined;
      const dismiss = Boolean(activeMatch);
      const actual = activeMatch?.state !== "spawning" ? activeMatch?.canFight : undefined;
      const canFight = actual ?? (typeof stellarCombat !== "undefined" &&
        stellarCombat?.rows?.[view.variant.row]?.some(path => path.includes("/BehaviorTree/Monster/")));
      if (summonRole === "enemy") {
        view.combat.textContent = t("敌对阵营 · 原生 AI 交战", "Hostile · native AI combat");
      } else if (summonRole === "wild") {
        view.combat.textContent = t("原版阵营 · 原生野生 AI", "Vanilla faction · native AI");
      } else {
        view.combat.textContent = canFight ? t("可参战（实验）", "Can fight (experimental)") : t(...followOnly);
      }
      view.button.disabled = Boolean(pending) || !canCommand(snap, dismiss ? "dismiss_guest" : "summon_guest");
      if (dismiss) {
        view.button.textContent = t("解散", "Dismiss");
        view.button.setAttribute("aria-label", t(`解散${name(card)}`, `Dismiss ${name(card)}`));
      } else if (summonRole === "enemy") {
        view.button.textContent = t("召唤为敌人", "Summon as enemy");
        view.button.setAttribute("aria-label", t(`召唤${name(card)}为敌人`, `Summon ${name(card)} as enemy`));
      } else if (summonRole === "wild") {
        view.button.textContent = t("野生召唤", "Summon wild");
        view.button.setAttribute("aria-label", t(`野生召唤${name(card)}`, `Summon wild ${name(card)}`));
      } else {
        view.button.textContent = t("召唤为客串", "Summon as guest");
        view.button.setAttribute("aria-label", t(`召唤${name(card)}为客串`, `Summon ${name(card)} as guest`));
      }
    }

    function appendCards() {
      const end = Math.min(painted + pageSize, results.length);
      if (painted >= end) return;
      const snap = api.snapshot();
      const fragment = document.createDocumentFragment();
      for (; painted < end; painted++) {
        const {card, variants} = results[painted];
        const element = template.content.firstElementChild.cloneNode(true);
        const view = {element, variants, select: element.querySelector("select"), button: element.querySelector("button"),
          image: element.querySelector("img"), hp: element.querySelector(".codex-health"),
          section: element.querySelector(".codex-section"), combat: element.querySelector(".codex-combat")};
        element.querySelector("h2").textContent = name(card);
        view.select.setAttribute("aria-label", t(`${name(card)}的款式`, `${name(card)} variant`));
        view.select.replaceChildren(...variants.map(variant => new Option(t(variant.labels.zh, variant.labels.en), variant.row)));
        view.select.hidden = variants.length < 2;
        view.select.addEventListener("change", () => {
          choices.set(card, byRow.get(view.select.value).variant);
          updateVariant(card, view);
          updateAction(card, view, api.snapshot());
        });
        view.button.addEventListener("click", () => {
          const activeMatch = summonRole === "ally" ? findActiveByRow(view.variant.row) : undefined;
          if (activeMatch) void dismissGuest(activeMatch.row, activeMatch.id);
          else void changeGuest(view.variant.row, summonRole);
        });
        updateVariant(card, view);
        updateAction(card, view, snap);
        views.set(card, view);
        fragment.append(element);
      }
      grid.insertBefore(fragment, more);
      more.hidden = painted >= results.length;
    }

    const more = document.createElement("div");
    more.setAttribute("aria-hidden", "true");
    more.style.gridColumn = "1 / -1";
    grid.append(more);
    const observer = new IntersectionObserver(entries => {
      if (shown && entries.some(entry => entry.isIntersecting)) {
        appendCards();
        // A wide viewport may still have room after one batch.
        if (!more.hidden) { observer.unobserve(more); observer.observe(more); }
      }
    }, {root: grid, rootMargin: "0px 0px 180px"});
    observer.observe(more);

    function filterCards() {
      const query = search.value.trim().toLowerCase();
      results = [];
      for (const card of cards) {
        const variants = section === "all" ? card.variants : card.variants.filter(v => v.section === section);
        if (variants.length && (searchNames.get(card).includes(query) ||
          variants.some(v => searchVariants.get(v).includes(query)))) results.push({card, variants});
      }
      views.clear();
      painted = 0;
      grid.replaceChildren(more);
      grid.scrollTop = 0;
      empty.hidden = results.length > 0;
      more.hidden = !results.length;
      appendCards();
      if (shown && !more.hidden) {
        observer.unobserve(more);
        observer.observe(more);
      }
    }

    function buildCards() {
      title.textContent = t("图鉴", "Codex");
      search.placeholder = t("搜索角色", "Search characters");
      search.setAttribute("aria-label", search.placeholder);
      filters.setAttribute("aria-label", t("分类", "Category"));
      for (const button of filters.querySelectorAll("button")) button.textContent = t(...sections[button.dataset.section]);
      if (roleGroup) {
        roleGroup.setAttribute("aria-label", t("召唤身份", "Summon role"));
        for (const button of roleGroup.querySelectorAll("button")) {
          button.textContent = t(...roles[button.dataset.role]);
          button.setAttribute("aria-pressed", button.dataset.role === summonRole);
        }
      }
      empty.textContent = t("没有符合条件的角色。", "No matching characters.");
      filterCards();
    }

    function renderExtraGuests(snap, extras) {
      if (!squadExtra) return;
      squadExtra.hidden = extras.length === 0;
      if (!extras.length) {
        if (extraKey !== "") {
          extraKey = "";
          squadExtra.innerHTML = "";
        }
        return;
      }
      const structKey = JSON.stringify([api.language(), extras.map(item => [
        item.id || "", item.row || "", Boolean(item.canFight), item.state === "spawning", item.combatReason || ""
      ])]);
      const canDismiss = !pending && canCommand(snap, "dismiss_guest");
      const canCombat = !pending && canCommand(snap, "set_guest_combat");
      if (extraKey !== structKey) {
        extraKey = structKey;
        squadExtra.innerHTML = extras.map(item => {
          const displayName = guestName(item.row);
          const showMode = item.canFight === true && item.state !== "spawning";
          const showNote = item.canFight === false && item.state !== "spawning";
          const noteText = item.combatReason === "tree_unavailable"
            ? t("只跟随（暂无法参战）", "Follow only (combat unavailable)") : t(...followOnly);
          return `<div class="unit guest-extra-item" data-on="1" data-guest-slot="${html(item.id || "")}">
            <div class="who"><b>${html(displayName)}</b><span class="state"></span>
              ${showNote ? `<small class="guest-combat-note">${html(noteText)}</small>` : ""}</div>
            <div class="unit-actions">
              ${showMode ? `<div class="seg guest-combat" role="group" aria-label="${html(t("客串行动", "Guest behavior"))}">
                <button type="button" data-extra-fight="true" data-guest-id="${html(item.id || "")}">${html(t("参战", "Fight"))}</button>
                <button type="button" data-extra-fight="false" data-guest-id="${html(item.id || "")}">${html(t(...followOnly))}</button>
              </div>` : ""}
              <button class="ghost" type="button" data-extra-dismiss="${html(item.id || "")}" data-extra-row="${html(item.row)}"
                aria-label="${html(t(`解散客串同伴${displayName}`, `Dismiss guest ${displayName}`))}">${html(t("解散", "Dismiss"))}</button>
            </div>
          </div>`;
        }).join("");
      }
      const nodes = squadExtra.querySelectorAll(".guest-extra-item");
      extras.forEach((item, index) => {
        const node = nodes[index];
        if (!node) return;
        const distance = Number.isFinite(item.distance) ? ` · ${(item.distance / 100).toFixed(1)} m` : "";
        const label = Object.hasOwn(states, item.state) ? t(...states[item.state]) : "—";
        const stateText = `${t("客串", "Guest")} · ${label}${distance}`;
        const stateEl = node.querySelector(".state");
        if (stateEl && stateEl.textContent !== stateText) stateEl.textContent = stateText;
        for (const btn of node.querySelectorAll("[data-extra-fight]")) {
          const pressed = String((btn.dataset.extraFight === "true") === (item.fight === true));
          if (btn.getAttribute("aria-pressed") !== pressed) btn.setAttribute("aria-pressed", pressed);
          if (btn.disabled !== !canCombat) btn.disabled = !canCombat;
        }
        const dismissBtn = node.querySelector("[data-extra-dismiss]");
        if (dismissBtn && dismissBtn.disabled !== !canDismiss) dismissBtn.disabled = !canDismiss;
      });
    }

    function refresh() {
      const snap = api.snapshot();
      activeGuests = guestList(snap);
      const current = activeGuests[0] ?? null;
      const worldCount = snap.connected ? (snap.status?.worldSpawns?.count ?? 0) : 0;
      const row = current?.row || undefined;
      if (pending) {
        const switching = pending.fight !== undefined;
        const worldAction = pending.world === true;
        const targetGuest = pending.id ? activeGuests.find(item => item.id === pending.id)
          : pending.row ? findActiveByRow(pending.row) : current;
        const superseded = switching && (!targetGuest || targetGuest.canFight !== true);
        const confirmed = worldAction
          || (pending.dismiss
            ? (pending.id ? !activeGuests.some(item => item.id === pending.id) : !findActiveByRow(pending.dismissRow))
            : Boolean(targetGuest) && (!switching || pending.fight === targetGuest.fight));
        if (!snap.connected || pending.session !== snap.status?.session || superseded || (!pending.waiting && confirmed)) {
          pending = undefined;
        }
      }
      if (clearButton) {
        const clearTotal = worldCount + (activeGuests.length > 1 || worldCount > 0 ? activeGuests.length : 0);
        const showClear = worldCount > 0 || activeGuests.length > 1;
        clearButton.hidden = !showClear;
        if (showClear) {
          clearButton.textContent = t(`清理召唤物 (${clearTotal})`, `Clear spawns (${clearTotal})`);
          clearButton.disabled = Boolean(pending) || !canCommand(snap, "clear_codex");
        }
      }
      if (row !== guestRow) {
        guestRow = row;
        const entry = byRow.get(row);
        if (entry) {
          choices.set(entry.card, entry.variant);
          const view = views.get(entry.card);
          if (view?.variants.length) updateVariant(entry.card, view);
        }
      }

      squadRow.hidden = !row;
      if (row) {
        const distance = Number.isFinite(current.distance) ? ` · ${(current.distance / 100).toFixed(1)} m` : "";
        const label = Object.hasOwn(states, current.state) ? t(...states[current.state]) : "—";
        squadName.textContent = guestName(row);
        squadState.textContent = `${t("客串", "Guest")} · ${label}${distance}`;
        squadDismiss.textContent = t("解散", "Dismiss");
        squadDismiss.setAttribute("aria-label", t(`解散客串同伴${guestName(row)}`, `Dismiss guest ${guestName(row)}`));
        squadDismiss.disabled = Boolean(pending) || !canCommand(snap, "dismiss_guest");
        squadMode.hidden = current.canFight !== true || current.state === "spawning";
        squadMode.setAttribute("aria-label", t("客串行动", "Guest behavior"));
        for (const button of squadModes) {
          const fight = button.dataset.guestFight === "true";
          button.textContent = fight ? t("参战", "Fight") : t(...followOnly);
          button.setAttribute("aria-pressed", fight === current.fight);
          button.disabled = Boolean(pending) || !canCommand(snap, "set_guest_combat");
        }
        squadCombatNote.hidden = current.canFight !== false || current.state === "spawning";
        squadCombatNote.textContent = current.combatReason === "tree_unavailable" ?
          t("只跟随（暂无法参战）", "Follow only (combat unavailable)") : t(...followOnly);
      }
      renderExtraGuests(snap, activeGuests.slice(1));
      if (offlineHint) {
        offlineHint.hidden = Boolean(snap.connected);
        if (!snap.connected) {
          const hs = snap.settings;
          const needsInstall = hs?.gameFound === false || hs?.ue4ss === false || hs?.installed === false;
          const text = needsInstall
            ? t("当前可离线浏览图鉴；召唤前请先在游戏目录安装 SB-UE4SS 1.3，前往「设置」页点击「安装」，再启动游戏读档进入场景。",
                "You can browse the Codex offline. To summon, install SB-UE4SS 1.3 in the game folder, click Install in Settings, then launch the game and load a save.")
            : hs?.gameRunning === true
              ? t("检测到游戏正在运行但尚未连接：请先读档进入可操作画面；若按钮仍灰置无反应，请确认使用的是剑星专用 SB-UE4SS 1.3（旧版无法生效）且已在「设置」页点击「安装」。",
                  "Stellar Blade is running without a link: load into gameplay first. If summon buttons stay disabled, confirm SB-UE4SS 1.3 is installed (older builds do not work) and Install was clicked in Settings.")
              : t("当前可离线浏览 605 个单位；启动游戏并读档后即可直接点击召唤（若进游戏后仍无法召唤，请确认已安装 SB-UE4SS 1.3 且已在「设置」页完成安装）。",
                  "Browse all 605 units offline; launch Stellar Blade and load a save to summon (if summoning stays disabled in game, confirm SB-UE4SS 1.3 is installed and Install was clicked in Settings).");
          if (offlineHint.textContent !== text) offlineHint.textContent = text;
        }
      }

      if (!shown) return;
      const nextKey = JSON.stringify([api.language(), activeGuests.map(g => [g.id, g.row, g.canFight, g.state]),
        summonRole, worldCount, Boolean(pending),
        canCommand(snap, "summon_guest"), canCommand(snap, "dismiss_guest")]);
      if (locale !== api.language()) {
        locale = api.language();
        buildCards();
      }
      if (actionKey !== nextKey) {
        actionKey = nextKey;
        for (const [card, view] of views) updateAction(card, view, snap);
      }
    }

    function dismissGuest(targetRow, slotId) {
      const snap = api.snapshot();
      if (pending || !canCommand(snap, "dismiss_guest") || !activeGuests.length) return;
      const chosenRow = targetRow ?? guestRow;
      const useSlot = activeGuests.length > 1;
      const args = useSlot ? (slotId ? {id: slotId} : {row: chosenRow}) : {};
      return guestCommand("dismiss_guest", args, {dismiss: true, dismissRow: chosenRow, id: slotId}, () => {
        const label = guestName(chosenRow);
        return t(`${label}已离队`, `${label} dismissed.`);
      });
    }

    function changeGuest(row, role = "ally") {
      if (row === undefined) return dismissGuest(guestRow, activeGuests[0]?.id);
      const snap = api.snapshot();
      if (pending || !canCommand(snap, "summon_guest")) return;
      const world = role !== "ally";
      const args = world ? {row, role} : {row};
      return guestCommand("summon_guest", args, {row: world ? guestRow : row, world}, () => {
        const label = guestName(row);
        if (role === "enemy") return t(`已召唤敌方 ${label}`, `Summoned enemy ${label}.`);
        if (role === "wild") return t(`已野生召唤 ${label}`, `Summoned wild ${label}.`);
        return t(`${label}已加入客串`, `${label} joined as a guest.`);
      });
    }

    function clearWorldSpawns() {
      const snap = api.snapshot();
      if (pending || !canCommand(snap, "clear_codex")) return;
      return guestCommand("clear_codex", {}, {row: undefined, world: true}, () =>
        t("已清理图鉴召唤物。", "Cleared Codex spawns."));
    }

    function setGuestCombat(fight, slotId) {
      const snap = api.snapshot();
      const guest = slotId ? activeGuests.find(item => item.id === slotId) : activeGuests[0];
      if (pending || guest?.canFight !== true || guest.fight === fight || !canCommand(snap, "set_guest_combat")) return;
      const args = activeGuests.length > 1 && slotId ? {fight, id: slotId} : {fight};
      return guestCommand("set_guest_combat", args, {row: guest.row, id: slotId, fight}, () => fight ?
        t("客串已设为参战。", "Guest combat enabled.") : t("客串已设为只跟随。", "The guest will only follow."));
    }

    async function guestCommand(cmd, args, target, success) {
      const attempt = {...target, session: api.snapshot().status?.session, waiting: true};
      pending = attempt;
      refresh();
      try {
        const result = await api.command(cmd, args, {success});
        if (pending !== attempt) return;
        if (!result.ok) pending = undefined;
        else {
          attempt.waiting = false;
          setTimeout(() => {
            if (pending === attempt) {
              pending = undefined;
              refresh();
            }
          }, 1200);
        }
      } catch {
        if (pending === attempt) pending = undefined;
      } finally {
        refresh();
      }
    }

    search.addEventListener("input", filterCards);
    filters.addEventListener("click", event => {
      const button = event.target.closest("button[data-section]");
      if (!button) return;
      section = button.dataset.section;
      for (const item of filters.querySelectorAll("button")) item.setAttribute("aria-pressed", item === button);
      filterCards();
    });
    roleGroup?.addEventListener("click", event => {
      const button = event.target.closest("button[data-role]");
      if (!button || button.dataset.role === summonRole) return;
      summonRole = button.dataset.role;
      for (const item of roleGroup.querySelectorAll("button")) item.setAttribute("aria-pressed", item === button);
      refresh();
    });
    clearButton?.addEventListener("click", () => { void clearWorldSpawns(); });
    squadDismiss.addEventListener("click", () => { void dismissGuest(guestRow, activeGuests[0]?.id); });
    squadMode.addEventListener("click", event => {
      const button = event.target.closest("[data-guest-fight]");
      if (button) void setGuestCombat(button.dataset.guestFight === "true", activeGuests[0]?.id);
    });
    squadExtra?.addEventListener("click", event => {
      const dismissBtn = event.target.closest("[data-extra-dismiss]");
      if (dismissBtn) {
        void dismissGuest(dismissBtn.dataset.extraRow, dismissBtn.dataset.extraDismiss || undefined);
        return;
      }
      const fightBtn = event.target.closest("[data-extra-fight]");
      if (fightBtn) {
        void setGuestCombat(fightBtn.dataset.extraFight === "true", fightBtn.dataset.guestId || undefined);
      }
    });
    return {
      render(visible) {
        const becameVisible = visible && !shown;
        shown = visible;
        refresh();
        if (becameVisible && !more.hidden) {
          observer.unobserve(more);
          observer.observe(more);
        }
      }
    };
  }

  window.SCCodex = {create};
})();
