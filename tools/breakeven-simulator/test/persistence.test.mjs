import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";
import { pathToFileURL, fileURLToPath } from "node:url";
const { chromium } = createRequire(import.meta.url)("playwright");
const URL_ = pathToFileURL(fileURLToPath(new URL("../index.html", import.meta.url))).href;
const KEY = "joobq-breakeven-v1";
let browser;
before(async () => { browser = await chromium.launch(); }); after(() => browser?.close());
async function open(stored) {
  const context = await browser.newContext(), page = await context.newPage(), errors = [];
  page.setDefaultTimeout(3000);
  page.on("console", (m) => m.type() === "error" && errors.push(m.text()));
  page.on("pageerror", (e) => errors.push(String(e)));
  if (stored !== undefined) await context.addInitScript(([k, v]) => localStorage.setItem(k, v), [KEY, stored]);
  await page.goto(URL_);
  return { context, page, errors };
}
const kpi = async (p, k) => (await p.locator(`[data-kpi=${k}] strong`).innerText()).trim();
const out = async (p, k) => (await p.locator(`output[for=${k}]`).innerText()).trim();
const set = async (p, k, v) => { await p.locator(`#${k}`).fill(String(v)); await p.locator(`#${k}`).dispatchEvent("input"); };
const vis = (p, ...sels) => Promise.all(sels.map((s) => p.locator(s).isVisible()));
const modeB = (p) => p.locator("input[name=mode][value=aftertax]").check();
test("visibility of entity, salaryShare and caveat by mode and entity", async () => {
  const { context, page } = await open();
  for (const s of ["#entity", "#salaryShare", "label[for=salaryShare]", "[data-testid=tax-caveat]"]) assert.equal(await page.locator(s).isVisible(), false, `A ${s}`);
  await modeB(page);
  assert.deepEqual(await vis(page, "#entity", "[data-testid=tax-caveat]"), [true, true]);
  assert.deepEqual(await vis(page, "#salaryShare", "label[for=salaryShare]"), [false, false]);
  await page.locator("#entity").selectOption("scorp");
  assert.deepEqual(await vis(page, "#salaryShare", "label[for=salaryShare]"), [true, true]);
  await context.close();
});
test("scorp tiles and caveat text", async () => {
  const { context, page } = await open();
  await modeB(page); await page.locator("#entity").selectOption("scorp");
  assert.equal(await page.locator("#salaryShare").inputValue(), "40");
  assert.equal(await kpi(page, "logos"), "184");
  await set(page, "salaryShare", 60);
  assert.equal(await kpi(page, "logos"), "186");
  const text = await page.locator("[data-testid=tax-caveat]").innerText();
  for (const w of ["not tax advice", "2025", "QBI", "reasonable"]) assert.match(text, new RegExp(w, "i"), w);
  await context.close();
});
test("reload restores state; reset restores defaults and persists", async () => {
  const { context, page } = await open();
  await set(page, "monthlyPrice", 199); await modeB(page); await page.locator("#entity").selectOption("scorp");
  const [logos, draw] = [await kpi(page, "logos"), await kpi(page, "draw")];
  await page.reload();
  assert.deepEqual([await page.locator("#monthlyPrice").inputValue(), await out(page, "monthlyPrice")], ["199", "$199"]);
  assert.equal(await page.locator("input[name=mode][value=aftertax]").isChecked(), true);
  assert.equal(await page.locator("#entity").inputValue(), "scorp");
  assert.deepEqual([await kpi(page, "logos"), await kpi(page, "draw")], [logos, draw]);
  assert.equal(JSON.parse(await page.evaluate((k) => localStorage.getItem(k), KEY)).inputs.monthlyPrice, 199);
  const check = async () => assert.deepEqual([await page.locator("#monthlyPrice").inputValue(), await kpi(page, "logos"),
    await page.locator("input[name=mode][value=pretax]").isChecked()], ["249", "114", true]);
  await page.locator("#reset").click(); await check();
  await page.reload(); await check();
  await context.close();
});
for (const [name, stored] of [["invalid JSON", "{not json"], ["bad values", '{"inputs":{"monthlyPrice":"abc","churn":99}}']]) {
  test(`stored ${name}: loads cleanly with defaults`, async () => {
    const { context, page, errors } = await open(stored);
    assert.equal(await page.locator("#monthlyPrice").inputValue(), "249");
    if (name === "bad values") assert.equal(await out(page, "churn"), "5%");
    assert.deepEqual(errors, []);
    await context.close();
  });
}
test("stored off-step or non-number values: what is shown is what is computed", async () => {
  const stored = JSON.stringify({ inputs: { monthlyPrice: 200.5, visitors: 1234, annualShare: "0.8" }, mode: "aftertax", entity: "scorp", salaryShare: 0.47 });
  const { context, page, errors } = await open(stored);
  const price = Number((await out(page, "monthlyPrice")).replace("$", ""));
  assert.equal(await out(page, "annualShare"), "40%"); // a string is not a stored number: default
  assert.equal(await kpi(page, "arpu"), "$" + (0.6 * price + (0.4 * price * 10) / 12).toFixed(2));
  const saved = await page.evaluate((k) => { document.querySelector("#reservePct").dispatchEvent(new Event("input")); return JSON.parse(localStorage.getItem(k)); }, KEY);
  assert.equal(saved.inputs.monthlyPrice, price);
  assert.equal(saved.inputs.visitors, Number((await out(page, "visitors")).replace(",", "")));
  assert.equal(Math.round(saved.salaryShare * 100), Number((await out(page, "salaryShare")).replace("%", "")));
  assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= document.documentElement.clientWidth), true);
  assert.deepEqual(errors, []);
  await context.close();
});
