const assert = require("node:assert/strict");
const { resolve } = require("node:path");
const { pathToFileURL } = require("node:url");

const { chromium } = require(process.env.STELLAR_PLAYWRIGHT || "playwright");
const entry = pathToFileURL(resolve(process.argv[2] || "ui/index.html")).href;
const selector = id => `[data-t="${id}"]`;
const ids = ["raven", "tachy", "scarlet"];

async function ready(page, suffix = "") {
  await page.goto(entry + suffix);
  await page.locator('.link[data-connected="true"]').waitFor();
}

async function mockChecks(browser) {
  const page = await browser.newPage({ viewport: { width: 1180, height: 760 }, reducedMotion: "reduce" });
  const errors = [];
  page.on("pageerror", error => errors.push(error.message));
  try {
    await ready(page, "?mock=standby");
    await page.evaluate(() => localStorage.clear());
    await ready(page, "?mock=standby");
    await page.waitForFunction(() => {
      const brand = document.querySelector(".brand-icon");
      const favicon = document.querySelector('link[rel="icon"]');
      return brand?.complete && brand.naturalWidth > 0 && favicon?.href === brand.src;
    });
    assert.equal(await page.locator("html").getAttribute("lang"), "zh-CN");
    assert.equal(await page.locator("#count").textContent(), "0 / 3 ACTIVE");
    assert.equal(await page.locator("#window-controls").isVisible(), false);
    assert.equal(await page.locator('[data-all="hold"]').isDisabled(), true);
    assert.equal(await page.locator('[data-hold="raven"]').isDisabled(), true);
    await page.locator('[data-select="raven"]').click();
    assert.equal(await page.locator('[data-id="raven"]').getAttribute("aria-selected"), "true");
    assert.equal(await page.locator("#count").textContent(), "0 / 3 ACTIVE");

    // All row clicks are accepted without waiting for the previous summon to finish.
    await page.evaluate(ids => ids.forEach(id => document.querySelector(`[data-t="${id}"]`).click()), ids);
    await page.waitForFunction(() => document.querySelector("#count").textContent === "3 / 3 ACTIVE");
    assert.equal(await page.locator('[data-id="raven"]').getAttribute("aria-selected"), "true");
    assert.equal(await page.locator(".toast").textContent(), "红莲已召唤");
    assert.equal(await page.locator("#ms").textContent(), "0.41 ms");
    assert.equal(await page.locator("#frame").textContent(), "16.6 ms");

    const holdRaven = page.locator('[data-hold="raven"]');
    const holdAll = page.locator('[data-all="hold"]');
    await holdRaven.click();
    await page.locator('[data-id="raven"] [data-state="holding"]').waitFor();
    assert.match(await page.locator('[data-id="raven"] .state').textContent(), /^待命/);
    assert.equal(await holdRaven.textContent(), "跟随");
    assert.equal(await holdAll.textContent(), "全体待命");
    assert.equal(await page.locator("#count").textContent(), "3 / 3 ACTIVE");
    await holdRaven.click();
    await page.locator('[data-id="raven"] [data-state="following"]').waitFor();
    await holdRaven.click();
    await page.locator('[data-id="raven"] [data-state="holding"]').waitFor();
    await holdAll.click();
    await page.waitForFunction(() => document.querySelectorAll('.unit [data-state="holding"]').length === 3);
    assert.equal(await holdAll.textContent(), "全体跟随");
    await holdAll.click();
    await page.waitForFunction(() => document.querySelectorAll('.unit [data-state="holding"]').length === 0);
    assert.equal(await holdAll.textContent(), "全体待命");

    await page.locator('[data-all="recall_all"]').click();
    await page.waitForFunction(() => document.querySelector("#head .live").textContent.includes("2.0 m"));
    await page.locator('[data-all="dismiss_all"]').click();
    await page.waitForFunction(() => document.querySelector("#count").textContent === "0 / 3 ACTIVE");
    await page.locator('[data-all="summon_all"]').click();
    await page.waitForFunction(() => document.querySelector("#count").textContent === "3 / 3 ACTIVE");
    await page.locator(selector("raven")).click();
    await page.waitForFunction(() => document.querySelector('[data-id="raven"]').dataset.on === "0");

    const revive = page.locator('[data-sw="revive"]');
    const reviveDelay = page.locator('[data-range="revive_delay"]');
    assert.equal(await revive.isEnabled(), true);
    assert.equal(await revive.getAttribute("aria-checked"), "true");
    assert.equal(await reviveDelay.isEnabled(), true);
    assert.equal(await reviveDelay.inputValue(), "20");
    assert.equal(await page.locator('.row:has([data-sw="revive"], [data-range="revive_delay"]) .soon').count(), 0);
    const regen = page.getByRole("switch", {name: "持续回血"});
    const rate = page.locator('[data-range="regen_rate"]');
    const damage = page.locator('[data-range="damage"]');
    const taken = page.locator('[data-range="taken"]');
    for (const field of ['[data-sw="regen"]', '[data-range="regen_rate"]', '[data-range="damage"]', '[data-range="taken"]']) {
      assert.equal(await page.locator(field).isEnabled(), true);
    }
    assert.equal(await regen.getAttribute("aria-checked"), "true");
    assert.equal(await rate.inputValue(), "2");
    assert.equal(await rate.getAttribute("min"), "1");
    assert.equal(await rate.getAttribute("max"), "10");
    assert.equal(await page.locator('[data-scene="boss"] .soon').textContent(), "即将支持");
    await regen.click();
    await rate.fill("8");
    await damage.fill("145");
    await taken.fill("60");
    assert.equal(await page.locator('#grid [data-sw="sprint"]').isEnabled(), true);
    await reviveDelay.fill("47");
    await revive.click();
    await page.locator('[data-seg="form"] [data-value="beast"]').click();
    await page.locator('[data-seg="follow"] [data-value="far"]').click();
    await page.locator('[data-sw="sprint"]').click();
    await page.locator('[data-sw="regroup"]').click();
    await page.waitForFunction(() => {
      const data = JSON.parse(localStorage.getItem("stellar-mock-config") || "null");
      const raven = data?.companions?.raven;
      return raven?.form === "beast" && raven.follow === "far" && !raven.sprint && !raven.regroup &&
        !raven.survival.revive && raven.survival.revive_delay === 47 && !raven.survival.regen &&
        raven.survival.regen_rate === 8 && raven.scaling.daily.damage === 145 && raven.scaling.daily.taken === 60;
    });
    const raven = await page.evaluate(() => JSON.parse(localStorage.getItem("stellar-mock-config")).companions.raven);
    assert.deepEqual(raven, {
      form: "beast", stance: "retaliate", follow: "far", sprint: false, regroup: false,
      survival: { regen: false, regen_rate: 8, revive: false, revive_delay: 47 },
      scaling: { daily: { damage: 145, taken: 60 }, boss: { damage: 120, taken: 70 } },
    });
    await page.locator('[data-scene="boss"]').click();
    assert.equal(await damage.inputValue(), "120");
    assert.equal(await damage.isDisabled(), true);
    assert.equal(await taken.isDisabled(), true);
    await page.locator('[data-scene="daily"]').click();
    assert.equal(await damage.inputValue(), "145");
    assert.equal(await taken.isEnabled(), true);
    assert.equal(await page.locator('[data-seg="stance"] [data-value="assist"]').isEnabled(), true);
    await page.locator(selector("raven")).click();
    await page.waitForFunction(() => document.querySelector(".toast")?.textContent === "渡鸦已召唤");

    await page.locator("#tab-settings").click();
    await page.locator('[data-scenario="combat"]').click();
    await page.locator("#tab-squad").click();
    assert.match(await page.locator('[data-id="tachy"] .state').textContent(), /FIGHTING/);
    await page.locator("#tab-settings").click();
    await page.locator('[data-scenario="offline"]').click();
    await page.locator("#tab-squad").click();
    assert.equal(await page.locator("#link-state").textContent(), "游戏未连接");
    assert.match(await page.locator("#squad-hint").textContent(), /SB-UE4SS 1\.3/);
    assert.equal(await page.locator(selector("raven")).isDisabled(), true);
    assert.equal(await page.locator("[data-all]:disabled").count(), 4);
    await page.locator("#tab-settings").click();
    await page.locator('[data-scenario="online"]').click();
    await page.locator("#tab-squad").click();
    assert.equal(await page.locator("#link-state").textContent(), "游戏已连接");
    assert.equal(await page.locator(selector("raven")).isEnabled(), true);
    assert.equal(await page.locator('[data-sw="hide_hat"]').count(), 0);
    await page.locator('[data-select="scarlet"]').click();
    const hideHat = page.locator('[data-sw="hide_hat"]');
    const refreshScarlet = page.locator('[data-refresh-appearance="scarlet"]');
    assert.equal(await hideHat.getAttribute("aria-checked"), "false");
    assert.equal(await refreshScarlet.isDisabled(), true);
    await hideHat.click();
    await page.waitForFunction(() => JSON.parse(localStorage.getItem("stellar-mock-config"))?.companions?.scarlet?.hide_hat === true);
    assert.equal(await hideHat.getAttribute("aria-checked"), "true");
    await page.locator(selector("scarlet")).click();
    await page.waitForFunction(() => document.querySelector('[data-id="scarlet"]').dataset.on === "1");
    assert.equal(await refreshScarlet.isEnabled(), true);
    await refreshScarlet.click();
    await page.waitForFunction(() => document.querySelector(".toast")?.textContent === "红莲外观已刷新");
    await page.setViewportSize({width: 980, height: 640});
    assert.equal(await page.locator(".rail").evaluate(rail => rail.getBoundingClientRect().bottom <= innerHeight - 18), true);
    assert.deepEqual(errors, []);
  } finally { await page.close(); }
}

async function wireChecks(browser) {
  const page = await browser.newPage();
  try {
    await page.addInitScript(() => {
      const bus = new EventTarget();
      window.recorded = [];
      const makeStatus = (session, language = "en", companions = []) => ({
        v: 1, type: "state", nativeDrag: true, connected: true, acrylic: true,
        settings: {language},
        status: {session, world: {state: "playable"}, companions},
      });
      const emit = data => bus.dispatchEvent(new MessageEvent("message", {data}));
      window.publishDown = (language, reviveRemaining) => {
        emit(makeStatus("session-b", language, [{id: "tachy", state: "down", reviveRemaining}]));
      };
      window.publishPresent = () => {
        emit(makeStatus("session-b", "en", [{id: "tachy", state: "following"}]));
      };
      Object.defineProperty(window.chrome, "webview", {value: {
        addEventListener: bus.addEventListener.bind(bus),
        postMessage(msg) {
          window.recorded.push(msg);
          if (msg.type === "ready") {
            queueMicrotask(() => emit(makeStatus("session-a")));
          } else if (msg.type === "minimize" || msg.type === "close") {
            queueMicrotask(() => emit({v: 1, type: "result", id: msg.id,
              ok: msg.type === "minimize", code: msg.type === "minimize" ? "ok" : "busy"}));
          } else if (msg.type === "saveConfig") {
            setTimeout(() => emit({v: 1, type: "result", id: msg.id, ok: true, code: "saved"}), 80);
          } else if (msg.type === "command" && msg.cmd === "hold") {
            const holding = Boolean(msg.args.id);
            queueMicrotask(() => {
              emit(makeStatus("session-b", "en", [{id: "tachy", state: holding ? "holding" : "following"}]));
              emit({v: 1, type: "result", id: msg.id, ok: true, code: "ok", data: {holding}});
            });
          } else if (msg.type === "command") {
            setTimeout(() => {
              emit(makeStatus("session-b"));
              emit({v: 1, type: "result", id: msg.id, ok: false, code: "timeout",
                message: "A raw error with implementation details"});
            }, 100);
          }
        },
      }});
    });
    await ready(page);
    assert.equal(await page.locator("html").getAttribute("lang"), "en");
    assert.equal(await page.locator("html").getAttribute("data-acrylic"), "true");
    assert.equal(await page.locator("#window-controls").isVisible(), true);
    await page.getByRole("button", {name: "Minimize"}).click();
    await page.getByRole("button", {name: "Close"}).click();
    assert.equal(await page.locator(".toast").textContent(), "Wait for the installation operation to finish.");
    await page.evaluate(ids => {
      document.querySelector('[data-seg="follow"] [data-value="near"]').click();
      document.querySelector('[data-sw="sprint"]').click();
      ids.forEach(id => document.querySelector(`[data-t="${id}"]`).click());
    }, ids);
    await page.waitForFunction(() => document.querySelector(".toast")?.textContent.includes("reconnected"));
    const sequence = await page.evaluate(() => window.recorded.map(msg => [msg.v, msg.type, msg.cmd, msg.args]));
    assert.deepEqual(sequence, [
      [1, "ready", undefined, undefined], [1, "minimize", undefined, undefined], [1, "close", undefined, undefined],
      [1, "saveConfig", undefined, undefined], [1, "saveConfig", undefined, undefined],
      [1, "command", "summon", {id: "raven"}],
    ]);
    const saved = await page.evaluate(() => window.recorded.filter(msg => msg.type === "saveConfig")
      .map(msg => [msg.config.companions.tachy.follow, msg.config.companions.tachy.sprint]));
    assert.deepEqual(saved, [["near", true], ["near", false]]);

    const tachyState = page.locator('[data-id="tachy"] .state');
    const detailState = page.locator("#head .live");
    await page.evaluate(() => window.publishDown("zh", 20));
    assert.equal(await tachyState.textContent(), "倒下，20 秒后归队");
    assert.equal(await detailState.textContent(), "倒下，20 秒后归队");
    await page.evaluate(() => window.publishDown("zh", 19));
    assert.equal(await tachyState.textContent(), "倒下，19 秒后归队");
    assert.equal(await detailState.textContent(), "倒下，19 秒后归队");
    await page.evaluate(() => window.publishDown("en", 19));
    assert.equal(await tachyState.textContent(), "Down, rejoins in 19s");
    assert.equal(await detailState.textContent(), "Down, rejoins in 19s");
    assert.equal(await page.locator("#count").textContent(), "0 / 3 ACTIVE");
    await page.getByRole("button", {name: "Dismiss Tachy"}).click();
    await page.waitForFunction(() => window.recorded.at(-1)?.cmd === "dismiss");
    assert.deepEqual(await page.evaluate(() => window.recorded.at(-1).args), {id: "tachy"});
    await page.getByText("The game did not confirm the result. Check the squad status.", {exact: true}).waitFor();
    await page.evaluate(() => window.publishPresent());
    await page.getByRole("button", {name: "Hold Tachy"}).click();
    await page.getByRole("button", {name: "Follow Tachy"}).waitFor();
    await page.getByRole("button", {name: "Follow all"}).click();
    await page.getByRole("button", {name: "Hold Tachy"}).waitFor();
    assert.deepEqual(await page.evaluate(() => window.recorded.filter(msg => msg.cmd === "hold").map(msg => msg.args)),
      [{id: "tachy"}, {}]);
  } finally { await page.close(); }
}

async function codexChecks(browser) {
  const page = await browser.newPage({viewport: {width: 980, height: 640}, reducedMotion: "reduce"});
  const errors = [];
  page.on("pageerror", error => errors.push(error.message));
  try {
    await page.addInitScript(() => {
      const bus = new EventTarget();
      const emit = data => bus.dispatchEvent(new MessageEvent("message", {data: {v: 1, ...data}}));
      let guest;
      let worldCount = 0;
      window.guestCommands = [];
      const publish = (language = "en", world = "playable", connected = true) => emit({
        type: "state", connected, settings: {language},
        status: {session: "codex-session", world: {state: world}, guest,
          worldSpawns: worldCount > 0 ? {count: worldCount} : undefined,
          features: {commands: ["summon_guest", "dismiss_guest", "set_guest_combat", "clear_codex"]}},
      });
      window.publishGuestState = publish;
      window.publishGuestCapability = (state, canFight, combatReason) => {
        guest = {...guest, state, canFight, fight: canFight, combatReason};
        publish();
      };
      Object.defineProperty(window.chrome, "webview", {value: {
        addEventListener: bus.addEventListener.bind(bus),
        postMessage(msg) {
          if (msg.type === "ready") queueMicrotask(() => publish());
          if (msg.type !== "command") return;
          window.guestCommands.push([msg.cmd, msg.args]);
          queueMicrotask(() => emit({type: "result", id: msg.id, ok: true, code: "ok"}));
          if (msg.cmd === "set_guest_combat") {
            window.applyGuestCombat = () => {
              guest = {...guest, fight: msg.args.fight, state: msg.args.fight ? "fighting" : "following"};
              window.applyGuestCombat = undefined;
              publish();
            };
            return;
          }
          setTimeout(() => {
            if (msg.cmd === "clear_codex") {
              worldCount = 0;
              publish();
              return;
            }
            if (msg.cmd === "summon_guest" && (msg.args.role === "enemy" || msg.args.role === "wild")) {
              worldCount++;
              publish();
              return;
            }
            const canFight = msg.args.row === "M_ElderPhase1";
            guest = msg.cmd === "summon_guest" ? {
              row: msg.args.row, state: "following", distance: 425, canFight, fight: canFight,
            } : undefined;
            publish();
          }, 50);
        },
      }});
    });
    await ready(page);
    const squadTab = page.getByRole("tab", {name: "Squad"});
    const codexTab = page.getByRole("tab", {name: "Codex"});
    await squadTab.focus();
    await squadTab.press("ArrowRight");
    assert.equal(await codexTab.getAttribute("aria-selected"), "true");
    await codexTab.press("ArrowRight");
    assert.equal(await page.getByRole("tab", {name: "Hotkeys"}).getAttribute("aria-selected"), "true");
    await codexTab.click();
    assert.equal(await page.locator("#codex-offline-hint").isHidden(), true);
    const search = page.getByRole("searchbox", {name: "Search characters"});
    const visibleCards = page.locator(".codex-card:visible");
    const catalog = await page.evaluate(() => {
      const mixed = window.SCCodexData.find(card => card.variants.some(variant => variant.row === "N_Adam"));
      const portrait = window.SCCodexData.find(card => card.variants.length === 1 && card.portrait);
      return {mixed, portrait};
    });
    const labels = {npc: "People", monster: "Monsters", boss: "Boss"};
    for (const label of Object.values(labels)) {
      await page.locator("#codex-filters").getByRole("button", {name: label, exact: true}).click();
      assert.ok(await visibleCards.count() > 0);
      assert.deepEqual(await visibleCards.locator(".codex-section").allTextContents().then(values => [...new Set(values)]), [label]);
    }
    await page.getByRole("button", {name: "All", exact: true}).click();
    await search.fill("N_TumblerDrone5");
    const drone = visibleCards.filter({has: page.getByRole("heading", {name: "Supply drone", exact: true})});
    await drone.locator("select").selectOption("N_TumblerDrone5");
    assert.equal(await drone.locator(".codex-section").textContent(), "Monsters");
    assert.equal(await drone.locator(".codex-combat").textContent(), "Follow only");
    await search.fill("no-matching-character-for-this-query");
    assert.equal(await visibleCards.count(), 0);
    await page.getByText("No matching characters.", {exact: true}).waitFor();
    await search.fill(catalog.portrait.labels.en);
    const portraitUrl = catalog.portrait.variants[0].portrait ?? catalog.portrait.portrait;
    const image = visibleCards.filter({has: page.getByRole("heading", {name: catalog.portrait.labels.en, exact: true})}).locator("img");
    assert.equal(await image.getAttribute("src"), portraitUrl);
    await image.scrollIntoViewIfNeeded();
    await page.waitForFunction(url => [...document.images].some(img => img.getAttribute("src") === url && img.naturalWidth > 0), portraitUrl);

    await search.fill(catalog.mixed.labels.zh);
    const mixedCard = visibleCards.filter({has: page.getByRole("heading", {name: catalog.mixed.labels.en, exact: true})});
    assert.equal(await mixedCard.count(), 1);
    assert.equal(await mixedCard.locator(".codex-combat").textContent(), "Follow only");
    const chosen = catalog.mixed.variants.find(variant => variant.row === "M_ElderPhase1");
    await page.locator("#codex-filters").getByRole("button", {name: labels[chosen.section], exact: true}).click();
    assert.deepEqual(await mixedCard.locator("option").evaluateAll(options => options.map(option => option.value)),
      catalog.mixed.variants.filter(variant => variant.section === chosen.section).map(variant => variant.row));
    await page.getByRole("button", {name: "All", exact: true}).click();
    await mixedCard.locator("select").selectOption(chosen.row);
    assert.equal(await mixedCard.locator(".codex-section").textContent(), labels[chosen.section]);
    assert.equal(await mixedCard.locator(".codex-health").textContent(), `Max health ${chosen.maxHP.toLocaleString("en")}`);
    assert.equal(await mixedCard.locator(".codex-combat").textContent(), "Can fight (experimental)");
    await mixedCard.getByRole("button", {name: /Summon/}).click();
    await mixedCard.getByRole("button", {name: /Dismiss/}).waitFor();
    await mixedCard.getByRole("button", {name: /Dismiss/}).click();
    await mixedCard.getByRole("button", {name: /Summon/}).click();
    await squadTab.click();
    const guest = page.locator("#squad-guest");
    await guest.waitFor();
    assert.equal(await guest.locator("b").textContent(), catalog.mixed.labels.en);
    assert.equal(await guest.locator(".state").textContent(), "Guest · Following · 4.3 m");
    assert.equal(await page.locator("#count").textContent(), "0 / 3 ACTIVE");
    assert.equal(await page.locator(".readout").evaluate(element => element.getBoundingClientRect().bottom <= innerHeight), true);
    const mode = guest.getByRole("group", {name: "Guest behavior"});
    const fight = mode.getByRole("button", {name: "Fight", exact: true});
    const followOnly = mode.getByRole("button", {name: "Follow only", exact: true});
    assert.equal(await fight.getAttribute("aria-pressed"), "true");
    await followOnly.click();
    await page.waitForFunction(() => typeof window.applyGuestCombat === "function");
    assert.equal(await fight.getAttribute("aria-pressed"), "true");
    assert.equal(await followOnly.isDisabled(), true);
    await page.evaluate(() => window.applyGuestCombat());
    assert.equal(await followOnly.getAttribute("aria-pressed"), "true");
    await fight.click();
    await page.waitForFunction(() => typeof window.applyGuestCombat === "function");
    await page.evaluate(() => window.applyGuestCombat());
    assert.equal(await fight.getAttribute("aria-pressed"), "true");
    assert.equal(await guest.locator(".state").textContent(), "Guest · Fighting · 4.3 m");

    await codexTab.click();
    assert.equal(await page.locator("#codex-offline-hint").isHidden(), true);
    await page.evaluate(() => window.publishGuestCapability("spawning", false));
    assert.equal(await mixedCard.locator(".codex-combat").textContent(), "Can fight (experimental)");
    await page.evaluate(() => window.publishGuestCapability("following", false, "tree_unavailable"));
    assert.equal(await mixedCard.locator(".codex-combat").textContent(), "Follow only");
    await squadTab.click();
    assert.equal(await mode.isVisible(), false);
    await guest.getByText("Follow only (combat unavailable)", {exact: true}).waitFor();
    await guest.getByRole("button", {name: `Dismiss guest ${catalog.mixed.labels.en}`}).click();
    await guest.waitFor({state: "hidden"});
    assert.deepEqual(await page.evaluate(() => window.guestCommands), [
      ["summon_guest", {row: chosen.row}], ["dismiss_guest", {}],
      ["summon_guest", {row: chosen.row}], ["set_guest_combat", {fight: false}],
      ["set_guest_combat", {fight: true}], ["dismiss_guest", {}],
    ]);

    await codexTab.click();
    assert.equal(await page.locator("#codex-offline-hint").isHidden(), true);
    await page.locator('#codex-roles [data-role="enemy"]').click();
    await mixedCard.getByRole("button", {name: /Summon .* as enemy/}).click();
    const clearBtn = page.locator("#codex-clear");
    await clearBtn.waitFor({state: "visible"});
    assert.equal(await clearBtn.textContent(), "Clear spawns (1)");
    await clearBtn.click();
    await clearBtn.waitFor({state: "hidden"});
    await page.locator('#codex-roles [data-role="ally"]').click();

    await page.evaluate(() => window.publishGuestState("zh", "playable", false));
    await page.getByRole("tab", {name: "图鉴"}).click();
    assert.equal(await page.locator("#codex-offline-hint").isHidden(), false);
    assert.match(await page.locator("#codex-offline-hint").textContent(), /SB-UE4SS 1\.3/);
    await page.getByRole("searchbox", {name: "搜索角色"}).fill(catalog.mixed.labels.en);
    const translated = visibleCards.filter({has: page.getByRole("heading", {name: catalog.mixed.labels.zh, exact: true})});
    assert.equal(await translated.getByRole("button", {name: /召唤/}).isDisabled(), true);
    assert.equal(await translated.locator(".codex-combat").textContent(), "可参战（实验）");
    assert.deepEqual(errors, []);
  } finally { await page.close(); }
}

(async () => {
  const browser = await chromium.launch({headless: true, channel: process.env.STELLAR_BROWSER_CHANNEL || "msedge"});
  try {
    await mockChecks(browser);
    await wireChecks(browser);
    await codexChecks(browser);
    console.log("PASS: rapid summons, group actions, individual/group hold, perf, survival, daily stats, Boss support label, receipts, and session-safe queue.");
    console.log("PASS: Codex navigation, bilingual search, categories, variant selection, portraits, guest commands, combat badges and controls.");
  } finally { await browser.close(); }
})().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
