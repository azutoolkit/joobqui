import { test, before, after, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";
import { pathToFileURL, fileURLToPath } from "node:url";
const { chromium } = createRequire(import.meta.url)("playwright");
const URL_ = pathToFileURL(fileURLToPath(new URL("../index.html", import.meta.url))).href;
const SLIDERS = { // key: [min, max, step, default, shown]
  monthlyPrice: [149, 399, 1, 149, "$149"], annualShare: [0, 80, 5, 40, "40%"],
  visitors: [500, 50000, 500, 4000, "4,000"], visitorToOss: [0.5, 15, 0.5, 4, "4%"],
  ossToPro: [0.5, 10, 0.5, 3, "3%"], churn: [0.5, 5, 0.1, 1.5, "1.5%"],
  fixedOpex: [0, 2000, 25, 125, "$125"], reservePct: [0, 50, 5, 0, "0%"],
};
let browser, page, errors = [], outside = [];
before(async () => {
  browser = await chromium.launch();
  page = await browser.newPage();
  page.setDefaultTimeout(3000);
  page.on("console", (m) => m.type() === "error" && errors.push(m.text()));
  page.on("pageerror", (e) => errors.push(String(e)));
  page.on("request", (r) => !r.url().startsWith("file://") && outside.push(r.url()));
});
beforeEach(async () => { await page.goto(URL_); await page.evaluate(() => localStorage.clear()); await page.reload(); });
after(async () => { await browser?.close(); });
const kpi = async (k) => (await page.locator(`[data-kpi=${k}] strong`).innerText()).trim();
const out = async (k) => (await page.locator(`output[for=${k}]`).innerText()).trim();
const set = async (k, v) => { await page.locator(`#${k}`).fill(String(v)); await page.locator(`#${k}`).dispatchEvent("input"); };
test("eight sliders: ranges, defaults, labels, formatted outputs", async () => {
  for (const [key, [min, max, step, def, shown]] of Object.entries(SLIDERS)) {
    const el = page.locator(`input[type=range]#${key}`);
    assert.equal(await el.count(), 1, `${key} exists`);
    assert.deepEqual((await Promise.all(["min", "max", "step"].map((a) => el.getAttribute(a)))).map(Number), [min, max, step], key);
    assert.equal(Number(await el.inputValue()), def, `${key} default`);
    assert.notEqual((await page.locator(`label[for=${key}]`).innerText()).trim(), "", `${key} label`);
    assert.equal(await out(key), shown, `${key} output`);
  }
});
test("monthlyPrice 249: ARPU 0.6*249 + 0.4*2490/12 = 232.40; default 149 gives 139.07", async () => {
  assert.deepEqual([await kpi("arpu"), await out("monthlyPrice")], ["$139.07", "$149"]);
  await set("monthlyPrice", 249);
  assert.deepEqual([await kpi("arpu"), await out("monthlyPrice")], ["$232.40", "$249"]);
});
test("ArrowRight on annualShare: 45, ARPU 0.55*149 + 0.45*124.1667 = 137.83", async () => {
  await page.locator("#annualShare").focus();
  await page.keyboard.press("ArrowRight");
  assert.deepEqual([await page.locator("#annualShare").inputValue(), await kpi("arpu")], ["45", "$137.83"]);
});
test("reservePct 20 gives 239 logos; fixedOpex 0 gives break-even 0", async () => {
  await set("reservePct", 20);
  assert.equal(await kpi("logos"), "239");
  await set("reservePct", 0); await set("fixedOpex", 0);
  assert.equal(await kpi("breakEven"), "0");
});
test("no console errors and no network requests", () => {
  assert.deepEqual([errors, outside], [[], []]);
});
