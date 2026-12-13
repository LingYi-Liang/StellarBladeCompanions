const assert = require("node:assert/strict");
const { resolve } = require("node:path");
const { pathToFileURL } = require("node:url");
const { chromium } = require(process.env.STELLAR_PLAYWRIGHT || "playwright");

const url = pathToFileURL(resolve(process.argv[2] || "ui/index.html")).href;

async function checkPages(browser) {
  const page = await browser.newPage({ viewport: { width: 1180, height: 760 }, locale: "en-US" });
  page.setDefaultTimeout(5000);
  const errors = [];
  page.on("pageerror", error => errors.push(error.message));
  await page.addInitScript(() => {
    window.sampleButtons = new Array(16).fill(false);
    Object.defineProperty(navigator, "getGamepads", {
      value: () => [{
        index: 0, mapping: "standard",
        buttons: window.sampleButtons.map(pressed => ({ pressed, value: Number(pressed) }))
      }]
    });
  });
  await page.goto(url);
  await page.locator('.link[data-connected="true"]').waitFor();
  assert.equal(await page.locator("html").getAttribute("lang"), "zh-CN");
  await page.locator("#tab-hotkeys").click();

  const ravenKey = page.locator('[data-bind="keyboard:raven"]');
  const holdKey = page.locator('[data-bind="keyboard:hold_all"]');
  const holdPad = page.locator('[data-bind="gamepad:hold_all"]');
  const bindingNote = page.locator("[data-binding-note]");
  assert.equal(await holdKey.locator("kbd").textContent(), "F10");
  assert.deepEqual(await holdPad.locator("kbd").allTextContents(), ["未设置"]);
  await ravenKey.click();
  await page.keyboard.press("F7");
  assert.match(await bindingNote.textContent(), /已用于「迅驰」/);
  assert.equal(await ravenKey.getAttribute("aria-pressed"), "true");
  await page.keyboard.press("F10");
  assert.match(await bindingNote.textContent(), /已用于「全体待命」/);
  await page.keyboard.press("F11");
  await page.waitForFunction(() => JSON.parse(localStorage.getItem("stellar-mock-config"))?.keys.keyboard.raven === "F11");
  assert.equal(await ravenKey.locator("kbd").textContent(), "F11");
  await ravenKey.click();
  await page.keyboard.press("Escape");
  assert.match(await bindingNote.textContent(), /已取消录制/);
  await holdKey.click();
  await page.keyboard.press("F12");
  await page.waitForFunction(() => JSON.parse(localStorage.getItem("stellar-mock-config"))?.keys.keyboard.hold_all === "F12");

  const modifier = page.locator('[data-bind="gamepad:modifier"]');
  await modifier.click();
  await page.evaluate(() => { window.sampleButtons[13] = true; });
  await page.waitForFunction(() => document.querySelector("[data-binding-note]").textContent.includes("全体召回"));
  await page.evaluate(() => { window.sampleButtons[13] = false; window.sampleButtons[5] = true; });
  await page.waitForFunction(() => JSON.parse(localStorage.getItem("stellar-mock-config"))?.keys.gamepad.modifier === "Gamepad_RightShoulder");
  assert.equal(await modifier.locator("kbd").textContent(), "RB");
  assert.deepEqual(await page.locator('[data-bind="gamepad:raven"] kbd').allTextContents(), ["RB", "←"]);
  await page.evaluate(() => { window.sampleButtons[5] = false; });
  await holdPad.click();
  await page.evaluate(() => { window.sampleButtons[14] = true; });
  await page.waitForFunction(() => document.querySelector("[data-binding-note]").textContent.includes("渡鸦"));
  await page.evaluate(() => { window.sampleButtons[14] = false; window.sampleButtons[0] = true; });
  await page.waitForFunction(() => JSON.parse(localStorage.getItem("stellar-mock-config"))?.keys.gamepad.hold_all === "Gamepad_FaceButton_Bottom");
  assert.deepEqual(await holdPad.locator("kbd").allTextContents(), ["RB", "A"]);
  await page.evaluate(() => { window.sampleButtons[0] = false; });
  await page.locator('[data-bind="gamepad:tachy"]').click();
  await page.locator("#tab-squad").click();
  await page.evaluate(() => { window.sampleButtons[0] = true; });
  await page.locator("#tab-hotkeys").click();
  assert.equal(await page.locator('[data-bind="gamepad:tachy"]').getAttribute("aria-pressed"), "false");
  await page.locator("[data-reset-keys]").click();
  await page.waitForFunction(() => {
    const keys = JSON.parse(localStorage.getItem("stellar-mock-config"))?.keys;
    return keys.keyboard.raven === "F6" && keys.gamepad.modifier === "Gamepad_LeftShoulder" &&
      keys.keyboard.hold_all === "F10" && keys.gamepad.hold_all === "None";
  });
  const cycleKey = page.locator('[data-bind="keyboard:cycle_stance"]');
  assert.equal(await cycleKey.locator("kbd").textContent(), "未设置");
  await cycleKey.click();
  await page.keyboard.press("KeyG");
  await page.waitForFunction(() => JSON.parse(localStorage.getItem("stellar-mock-config"))?.keys.keyboard.cycle_stance === "G");
  assert.equal(await cycleKey.locator("kbd").textContent(), "G");
  await page.locator('[data-clear-bind="keyboard:cycle_stance"]').click();
  await page.waitForFunction(() => JSON.parse(localStorage.getItem("stellar-mock-config"))?.keys.keyboard.cycle_stance === "None");
  assert.equal(await cycleKey.locator("kbd").textContent(), "未设置");

  // Controller R2 / RT binding: synthetic left-click from Steam Desktop Layout must not cancel active gamepad recording
  // or shift any binding button (including Controller modifier) out from under the cursor, and the quick-picker binds RT / R2 directly.
  await modifier.scrollIntoViewIfNeeded();
  const modifierBefore = await modifier.boundingBox();
  await modifier.click();
  const modifierAfter = await modifier.boundingBox();
  assert.equal(Math.round(modifierAfter.y), Math.round(modifierBefore.y), "unhiding pad-picker must not shift Controller modifier button");
  await page.locator("[data-cancel-bind]").click();

  const summonAllPad = page.locator('[data-bind="gamepad:summon_all"]');
  await summonAllPad.scrollIntoViewIfNeeded();
  const summonBefore = await summonAllPad.boundingBox();
  await summonAllPad.click();
  const summonAfter = await summonAllPad.boundingBox();
  assert.equal(Math.round(summonAfter.y), Math.round(summonBefore.y), "unhiding pad-picker must not shift combo bind button");
  assert.equal(await page.locator("[data-pad-picker]").isHidden(), false);
  await summonAllPad.click();
  assert.equal(await summonAllPad.getAttribute("aria-pressed"), "true", "re-clicking gamepad bind (Steam R2=LMB) must not cancel recording");
  await page.locator('[data-pick-pad="Gamepad_RightTrigger"]').click();
  await page.waitForFunction(() => JSON.parse(localStorage.getItem("stellar-mock-config"))?.keys.gamepad.summon_all === "Gamepad_RightTrigger");
  assert.deepEqual(await summonAllPad.locator("kbd").allTextContents(), ["LB", "RT"]);
  assert.equal(await page.locator("[data-pad-picker]").isHidden(), true);
  await page.locator('[data-clear-bind="gamepad:summon_all"]').click();
  await page.waitForFunction(() => JSON.parse(localStorage.getItem("stellar-mock-config"))?.keys.gamepad.summon_all === "None");

  await page.locator("#tab-settings").click();
  assert.equal(await page.locator('[data-operation="update"]').isDisabled(), true);
  const restoreSquad = page.getByRole("switch", { name: "恢复上次小队" });
  const passThrough = page.getByRole("switch", { name: "同伴可穿透" });
  const disableGrabs = page.getByRole("switch", { name: "禁用同伴投技" });
  const reduceImpact = page.getByRole("switch", { name: "减弱同伴击退与硬直" });
  const notices = page.getByRole("switch", { name: "游戏内提示" });
  assert.equal(await restoreSquad.getAttribute("aria-checked"), "false");
  assert.equal(await passThrough.getAttribute("aria-checked"), "true");
  assert.equal(await disableGrabs.getAttribute("aria-checked"), "true");
  assert.equal(await reduceImpact.getAttribute("aria-checked"), "true");
  assert.equal(await notices.getAttribute("aria-checked"), "true");
  await reduceImpact.click();
  await page.waitForFunction(() => JSON.parse(localStorage.getItem("stellar-mock-config"))?.reduce_impact === false);
  assert.equal(await reduceImpact.getAttribute("aria-checked"), "false");
  await reduceImpact.click();
  await page.waitForFunction(() => JSON.parse(localStorage.getItem("stellar-mock-config"))?.reduce_impact === true);
  assert.equal(await reduceImpact.getAttribute("aria-checked"), "true");
  await disableGrabs.click();
  await page.waitForFunction(() => JSON.parse(localStorage.getItem("stellar-mock-config"))?.disable_grabs === false);
  assert.equal(await disableGrabs.getAttribute("aria-checked"), "false");
  await disableGrabs.click();
  await page.waitForFunction(() => JSON.parse(localStorage.getItem("stellar-mock-config"))?.disable_grabs === true);
  assert.equal(await disableGrabs.getAttribute("aria-checked"), "true");
  await page.getByText("同伴不会挡住伊芙，伊芙可以直接穿过她们。", { exact: true }).waitFor();
  const npc = page.getByRole("button", {name: "同伴会被敌人攻击（默认）"});
  const drone = page.getByRole("button", {name: "同伴不会被攻击"});
  assert.equal(await npc.getAttribute("aria-pressed"), "true");
  assert.equal(await drone.getAttribute("aria-pressed"), "false");
  assert.equal(await page.evaluate(() => window.SCConfig.defaults({tribe_mode: "attackable"}).tribe_mode), "npc");
  assert.deepEqual(await page.evaluate(() => {
    const config = window.SCConfig.defaults({
      stale_root_flag: 123,
      companions: {raven: {stale_comp_flag: true, survival: {regen_rate: 20, stale_surv: 1}}},
      keys: {keyboard: {raven: "F10", tachy: "f11", stale_key: "F1"}, gamepad: {raven: "Gamepad_FaceButton_Top"}},
    });
    return [config.keys.keyboard.raven, config.keys.keyboard.hold_all, config.keys.gamepad.hold_all,
      config.companions.raven.survival.regen_rate, "stale_root_flag" in config,
      "stale_comp_flag" in config.companions.raven, "stale_key" in config.keys.keyboard];
  }), ["F10", "F12", "None", 10, false, false, false]);
  await drone.click();
  await restoreSquad.click();
  await page.waitForFunction(() => {
    const config = JSON.parse(localStorage.getItem("stellar-mock-config"));
    return config.tribe_mode === "drone" && config.restore_squad === true;
  });
  await passThrough.click();
  await page.waitForFunction(() => JSON.parse(localStorage.getItem("stellar-mock-config"))?.pass_through === false);
  assert.equal(await passThrough.getAttribute("aria-checked"), "false");
  await notices.click();
  await page.waitForFunction(() => JSON.parse(localStorage.getItem("stellar-mock-config"))?.notices === false);
  assert.equal(await notices.getAttribute("aria-checked"), "false");
  const diagnostics = page.locator(".aux-diagnostics");
  await diagnostics.locator("> summary").click();
  assert.equal(await diagnostics.evaluate(element => element.open), true);
  await page.locator('[data-scenario="offline"]').click();
  await page.locator('.link[data-connected="false"]').waitFor();
  assert.equal(await diagnostics.evaluate(element => element.open), true);
  await page.locator('[data-operation="update"]').click();
  await page.getByText("已安装 · 2.0.1", { exact: true }).waitFor();
  await page.locator('[data-operation="rollback"]').click();
  await page.getByText("已安装 · 2.0.0", { exact: true }).waitFor();
  assert.match(await page.locator("[data-ue4ss-note]").textContent(), /SB-UE4SS 1\.3/);
  await page.locator('[data-operation="uninstall"]').click();
  await page.getByText("未安装", { exact: true }).waitFor();
  await page.locator("#tab-squad").click();
  assert.match(await page.locator("#squad-hint").textContent(), /设置.*安装/);
  await page.locator("#tab-settings").click();
  await page.locator('[data-operation="install"]').click();
  await page.getByText("已安装 · 2.0.0", { exact: true }).waitFor();
  assert.equal(await page.locator(".aux-bulletin").evaluate(el => el.open), true);
  assert.equal(await page.locator(".aux-bulletin .bulletin-lead").textContent(), "手柄 LB+Y 贝塔技能冲突修复、纯手动包开箱记事本改键、连接排查提示与永久下载直链");
  await page.locator("[data-check-online]").click();
  await page.locator(".aux-offer").waitFor();
  await page.locator('.aux-offer [data-apply-version="2.3.7"]').click();
  await page.getByText("已安装 · 2.3.7", { exact: true }).waitFor();
  assert.match(await page.locator("#brand-sub").textContent(), /v2\.3\.7/);
  const history = page.locator(".aux-history");
  await history.locator("> summary").click();
  await history.locator('[data-apply-version="2.3.6-beta-2"]').click();
  await page.getByText("已安装 · 2.3.6-beta-2", { exact: true }).waitFor();
  assert.match(await page.locator("#brand-sub").textContent(), /v2\.3\.6-beta-2 · BETA/);
  await page.locator(".aux-bulletin .bulletin-sub").getByText("基于正式版 v2.3.5 的内测累积改动", { exact: true }).waitFor();
  await history.locator('[data-apply-version="2.3.5"]').click();
  await page.getByText("已安装 · 2.3.5", { exact: true }).waitFor();
  assert.match(await page.locator("#brand-sub").textContent(), /v2\.3\.5/);
  await page.locator('[name="gamePath"]').fill("D:\\Games\\StellarBlade");
  await page.getByRole("button", { name: "保存目录" }).click();
  await page.getByText("已保存游戏目录。").waitFor();
  assert.equal(await page.locator('[name="gamePath"]').inputValue(), "D:\\Games\\StellarBlade");
  await page.locator('[data-operation="selectGame"]').click();
  await page.getByText("已选定游戏目录。").waitFor();
  assert.equal(await page.locator('[name="gamePath"]').inputValue(), "C:\\Games\\StellarBlade");
  await page.locator('[data-scenario="combat"]').click();
  await page.locator('.link[data-connected="true"]').waitFor();
  await page.locator('[data-language="en"]').click();
  await page.getByRole("heading", { name: "Settings", exact: true }).waitFor();
  await page.reload();
  await page.getByRole("tab", { name: "Hotkeys" }).waitFor();
  assert.equal(await page.locator("html").getAttribute("lang"), "en");
  await page.locator("#tab-settings").click();
  assert.equal(await page.getByRole("button", {name: "Enemies ignore companions"}).getAttribute("aria-pressed"), "true");
  assert.equal(await page.getByRole("button", {name: "Enemies can attack companions (default)"}).getAttribute("aria-pressed"), "false");
  assert.equal(await page.getByRole("switch", { name: "Walk through companions" }).getAttribute("aria-checked"), "false");
  assert.equal(await page.getByRole("switch", { name: "In-game notices" }).getAttribute("aria-checked"), "false");
  assert.deepEqual(errors, []);
  await page.close();
}

(async () => {
  const browser = await chromium.launch({ channel: "msedge", headless: true });
  try {
    await checkPages(browser);
    console.log("PASS: keyboard/controller hold defaults, recording and conflicts, legacy settings, notices persistence, diagnostics, and mock install lifecycle.");
  } finally {
    await browser.close();
  }
})().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
