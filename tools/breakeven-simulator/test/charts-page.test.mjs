import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";
import { pathToFileURL, fileURLToPath } from "node:url";
const require = createRequire(import.meta.url);
const { chromium } = require("playwright");
const URL_ = pathToFileURL(fileURLToPath(new URL("../index.html", import.meta.url))).href;
let browser; before(async () => { browser = await chromium.launch(); }); after(() => browser?.close());
async function open() {
  const context = await browser.newContext(), page = await context.newPage(), errors = [], reqs = [];
  page.setDefaultTimeout(3000);
  page.on("console", (m) => m.type() === "error" && errors.push(m.text()));
  page.on("pageerror", (e) => errors.push(String(e)));
  page.on("request", (r) => !r.url().startsWith("file:") && reqs.push(r.url()));
  await page.goto(URL_);
  return { context, page, errors, reqs };
}
const set = async (p, k, v) => { await p.locator(`#${k}`).fill(String(v)); await p.locator(`#${k}`).dispatchEvent("input"); };
const bars = (p) => p.locator("#waterfall svg[role=img] rect.bar").count();
const sum = (p, id) => p.locator(`#${id} p.summary`).innerText().then((t) => t.trim());
test("waterfall on the page", async () => {
  const { context, page, errors, reqs } = await open();
  assert.equal(await bars(page), 5);
  const s = await sum(page, "waterfall");
  assert.equal(s, "Of $26,561.73 monthly revenue at 191 logos, $25,048.16 reaches the owner.");
  assert.equal(await page.locator("#waterfall svg[role=img]").getAttribute("aria-label"), s);
  await set(page, "reservePct", 20);
  assert.equal(await bars(page), 5); assert.notEqual(await sum(page, "waterfall"), s);
  await page.locator("input[name=mode][value=aftertax]").check();
  assert.equal(await bars(page), 6);
  assert.equal(await page.locator("#waterfall svg title", { hasText: "Taxes" }).count(), 1);
  assert.deepEqual([errors, reqs], [[], []]);
  await context.close();
});
test("trajectory on the page", async () => {
  const { context, page, errors, reqs } = await open();
  const s = await sum(page, "trajectory");
  assert.equal(s, "Month 24: 97 logos, $13,538.37 MRR, $198,211.58 cumulative cash.");
  await set(page, "churn", 5);
  assert.notEqual(await sum(page, "trajectory"), s);
  assert.deepEqual([errors, reqs], [[], []]);
  await context.close();
});
