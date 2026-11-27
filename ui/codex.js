/* Shows the offline Codex and the guest reported in the current game snapshot. */
(() => {
  const sections = {
    all: ["全部", "All"], npc: ["人物", "People"], monster: ["怪物", "Monsters"], boss: ["Boss", "Boss"],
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

  function create(api) {
    const $ = selector => document.querySelector(selector);
    const grid = $("#codex-grid");
    const title = $("#codex-page h1");
    const search = $("#codex-search");
    const filters = $("#codex-filters");
    const empty = $("#codex-empty");
    const template = $("#codex-card");
    const squadRow = $("#squad-guest");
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
    let locale, actionKey, pending, guestRow;

    const name = card => t(card.labels.zh, card.labels.en);
    const guestName = row => {
      const entry = byRow.get(row);
      return entry ? name(entry.card) : row;
    };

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
      const hp = variant.maxHP.toLocaleString(t("zh-CN", "en"));
      view.hp.textContent = t(`最大生命 ${hp}`, `Max health ${hp}`);
    }

    function updateAction(card, view, snap) {
      if (!view.variant) return;
      const dismiss = view.variant.row === guestRow;
      const guest = dismiss ? snap.status?.guest : undefined;
      const actual = guest?.state !== "spawning" ? guest?.canFight : undefined;
      const canFight = actual ?? stellarCombat.rows[view.variant.row]?.some(path => path.includes("/BehaviorTree/Monster/"));
      view.combat.textContent = canFight ? t("可参战（实验）", "Can fight (experimental)") : t(...followOnly);
      view.button.disabled = Boolean(pending) || !canCommand(snap, dismiss ? "dismiss_guest" : "summon_guest");
      view.button.textContent = dismiss ? t("解散", "Dismiss") : t("召唤为客串", "Summon as guest");
      const label = dismiss ? t(`解散${name(card)}`, `Dismiss ${name(card)}`) :
        t(`召唤${name(card)}为客串`, `Summon ${name(card)} as guest`);
      view.button.setAttribute("aria-label", label);
    }

    function filterCards() {
      const query = search.value.trim().toLowerCase();
      const snap = api.snapshot();
      let matched = false;
      for (const [card, view] of views) {
        if (view.filter !== section) {
          view.filter = section;
          view.variants = section === "all" ? card.variants : card.variants.filter(variant => variant.section === section);
          view.select.replaceChildren(...view.variants.map(variant =>
            new Option(t(variant.labels.zh, variant.labels.en), variant.row)));
          view.select.hidden = view.variants.length < 2;
          if (view.variants.length) {
            updateVariant(card, view);
            updateAction(card, view, snap);
          } else view.variant = undefined;
        }
        const matches = view.variants.length > 0 && (searchNames.get(card).includes(query) ||
          view.variants.some(variant => searchVariants.get(variant).includes(query)));
        view.element.hidden = !matches;
        matched ||= matches;
      }
      empty.hidden = matched;
      grid.scrollTop = 0;
    }

    function buildCards() {
      title.textContent = t("图鉴", "Codex");
      search.placeholder = t("搜索角色", "Search characters");
      search.setAttribute("aria-label", search.placeholder);
      filters.setAttribute("aria-label", t("分类", "Category"));
      for (const button of filters.querySelectorAll("button")) button.textContent = t(...sections[button.dataset.section]);
      empty.textContent = t("没有符合条件的角色。", "No matching characters.");
      const fragment = document.createDocumentFragment();
      for (const card of cards) {
        const element = template.content.firstElementChild.cloneNode(true);
        const view = {element, select: element.querySelector("select"), button: element.querySelector("button"),
          image: element.querySelector("img"), hp: element.querySelector(".codex-health"),
          section: element.querySelector(".codex-section"), combat: element.querySelector(".codex-combat")};
        element.querySelector("h2").textContent = name(card);
        view.select.setAttribute("aria-label", t(`${name(card)}的款式`, `${name(card)} variant`));
        view.select.addEventListener("change", () => {
          choices.set(card, byRow.get(view.select.value).variant);
          updateVariant(card, view);
          updateAction(card, view, api.snapshot());
        });
        view.button.addEventListener("click", () => {
          void changeGuest(view.variant.row === guestRow ? undefined : view.variant.row);
        });
        views.set(card, view);
        fragment.append(element);
      }
      grid.replaceChildren(fragment);
      filterCards();
    }

    function refresh() {
      const snap = api.snapshot();
      const current = snap.connected ? snap.status?.guest : null;
      const row = current?.row || undefined;
      if (pending) {
        const switching = pending.fight !== undefined;
        const superseded = switching && (pending.row !== row || current?.canFight !== true);
        const confirmed = pending.row === row && (!switching || pending.fight === current?.fight);
        if (!snap.connected || pending.session !== snap.status?.session || superseded || (!pending.waiting && confirmed)) {
          pending = undefined;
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

      if (!shown) return;
      const nextKey = JSON.stringify([api.language(), row, Boolean(pending), current?.canFight, current?.state === "spawning",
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

    function changeGuest(row) {
      const snap = api.snapshot();
      const dismiss = row === undefined;
      const cmd = dismiss ? "dismiss_guest" : "summon_guest";
      if (pending || !canCommand(snap, cmd) || (dismiss && !guestRow)) return;
      const actorRow = row ?? guestRow;
      return guestCommand(cmd, dismiss ? {} : {row}, {row}, () => {
        const label = guestName(actorRow);
        return dismiss ? t(`${label}已离队`, `${label} dismissed.`) :
          t(`${label}已加入客串`, `${label} joined as a guest.`);
      });
    }

    function setGuestCombat(fight) {
      const snap = api.snapshot();
      const guest = snap.status?.guest;
      if (pending || guest?.canFight !== true || guest.fight === fight || !canCommand(snap, "set_guest_combat")) return;
      return guestCommand("set_guest_combat", {fight}, {row: guest.row, fight}, () => fight ?
        t("客串已设为参战。", "Guest combat enabled.") : t("客串已设为只跟随。", "The guest will only follow."));
    }

    async function guestCommand(cmd, args, target, success) {
      const attempt = {...target, session: api.snapshot().status?.session, waiting: true};
      pending = attempt;
      refresh();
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
      refresh();
    }

    search.addEventListener("input", filterCards);
    filters.addEventListener("click", event => {
      const button = event.target.closest("button[data-section]");
      if (!button) return;
      section = button.dataset.section;
      for (const item of filters.querySelectorAll("button")) item.setAttribute("aria-pressed", item === button);
      filterCards();
    });
    squadDismiss.addEventListener("click", () => { void changeGuest(); });
    squadMode.addEventListener("click", event => {
      const button = event.target.closest("[data-guest-fight]");
      if (button) void setGuestCombat(button.dataset.guestFight === "true");
    });
    return {render(visible) { shown = visible; refresh(); }};
  }

  window.SCCodex = {create};
})();
