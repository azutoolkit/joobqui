import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";
import { pathToFileURL } from "node:url";
import { fileURLToPath } from "node:url";

const { chromium } = createRequire(import.meta.url)("playwright");
const URL_ = pathToFileURL(fileURLToPath(new URL("../index.html", import.meta.url))).href;
const KPIS = {
  arpu: "$139.07", fee: "$7.27", net: "$131.80", margin: "94.77%", breakEven: "1",
  logos: "191", mrr: "$26,561.73", draw: "$25,048.16", day1: "$6,506.30",
};

let browser, page, errors, outside;

before(async () => {
  browser = await chromium.launch();
  page = await browser.newPage();
  errors = [];
  outside = [];
  page.on("console", (m) => m.type() === "error" && errors.push(m.text()));
  page.on("pageerror", (e) => errors.push(String(e)));
  page.on("request", (r) => !r.url().startsWith("file://") && outside.push(r.url()));
  await page.goto(URL_);
});

after(async () => { await browser?.close(); });

const kpi = (key) => page.locator(`[data-kpi=${key}] strong`).innerText();

test("header and default tiles", async () => {
  assert.equal((await page.locator("h1").innerText()).trim(), "JoobQ break-even simulator");
  for (const [key, text] of Object.entries(KPIS)) assert.equal((await kpi(key)).trim(), text, key);
  assert.equal(await page.locator('input[name=mode][value=pretax]').isChecked(), true);
});

test("mode B changes logos and draw tile, and back", async () => {
  await page.locator('input[name=mode][value=aftertax]').check();
  assert.equal((await kpi("logos")).trim(), "318");
  assert.equal((await page.locator("[data-kpi=draw]").innerText()).includes("After-tax personal cash / month"), true);
  assert.equal((await kpi("draw")).trim(), "$25,048.69");
  await page.locator('input[name=mode][value=pretax]').check();
  assert.equal((await kpi("logos")).trim(), "191");
  assert.equal((await kpi("draw")).trim(), "$25,048.16");
});

test("tabular numerals and keyboard-switchable radios", async () => {
  const fvn = await page.evaluate(() => getComputedStyle(document.body).fontVariantNumeric);
  assert.match(fvn, /tabular-nums/);
  await page.locator('input[name=mode][value=pretax]').focus();
  await page.keyboard.press("ArrowDown");
  assert.equal((await kpi("logos")).trim(), "318");
});

test("no console errors and no network requests", () => {
  assert.deepEqual(errors, []);
  assert.deepEqual(outside, []);
});
