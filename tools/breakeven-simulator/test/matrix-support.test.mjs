import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";
import { pathToFileURL, fileURLToPath } from "node:url";
const require = createRequire(import.meta.url);
const { chromium } = require("playwright"), { supportBars } = require("../charts.js"), Sim = require("../model.js");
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
const cells = (p) => p.locator("#matrix table td").allInnerTexts().then((a) => a.map((t) => t.trim()));
const count = (s, re) => (s.match(re) || []).length;
test("supportBars: bars, titles, limit line, bounds, empty", () => {
  const svg = supportBars([{ logos: 114, hours: 0.66 }, { logos: 150, hours: 0.87 }]);
  assert.equal(count(svg, /<rect[^>]*class="[^"]*\bbar\b/g), 2);
  assert.equal(count(svg, /<title>[^<]*114[^<]*0\.66[^<]*<\/title>/g), 1);
  assert.equal(count(svg, /<title>[^<]*150[^<]*0\.87[^<]*<\/title>/g), 1);
  assert.match(svg, /<(line|path|rect)[^>]*class="[^"]*\blimit\b/);
  const [, , w, h] = svg.match(/viewBox="([\d.\s-]+)"/)[1].trim().split(/\s+/).map(Number);
  for (const m of supportBars([{ logos: 1, hours: 5 }]).matchAll(/<rect[^>]*class="[^"]*\bbar\b[^>]*>/g)) {
    const a = (n) => Number(m[0].match(new RegExp(`\\b${n}="([\\d.-]+)"`))[1]);
    assert.ok(a("y") >= 0 && a("y") + a("height") <= h + 1e-6 && a("x") + a("width") <= w + 1e-6);
  }
  assert.doesNotThrow(() => supportBars([]));
});
test("matrix on the page", async () => {
  const { context, page, errors, reqs } = await open();
  assert.match(await page.locator("#matrix table caption").innerText(), /not within 10 years/);
  const th = (s) => page.locator(`#matrix table th[scope=${s}]`).allInnerTexts().then((a) => a.map((t) => t.trim()));
  const cols = await th("col"), rows = await th("row");
  assert.equal(cols.length, 5); assert.ok(cols[0].includes("$149") && cols[4].includes("$399"));
  assert.equal(rows.length, 6); assert.ok(rows[0].includes("0.5%") && rows[5].includes("5%"));
  const c = await cells(page);
  assert.equal(c.length, 30); for (const t of c) assert.match(t, /^(\d+ mo|never)$/);
  assert.equal(c[2 * 5 + 2], "30 mo");
  assert.equal(c[2 * 5], "60 mo"); // the 149 column, 1.5% row: the default, highlighted
  assert.equal((await page.locator("#matrix td.current").innerText()).trim(), "60 mo");
  const m = Sim.sensitivityMatrix(Sim.DEFAULTS, [149, 199, 249, 299, 399], [0.005, 0.01, 0.015, 0.02, 0.03, 0.05]);
  assert.deepEqual(c, m.cells.flat().map((x) => (x === null ? "never" : `${x} mo`)));
  await set(page, "visitors", 500);
  assert.notEqual((await cells(page))[12], "30 mo");
  assert.deepEqual([errors, reqs], [[], []]);
  await context.close();
});
test("support summary and caveats", async () => {
  const { context, page, errors, reqs } = await open();
  assert.equal(await page.locator("#support svg[role=img]").count(), 1);
  const s = () => page.locator("#support p.summary").innerText().then((t) => t.trim());
  assert.equal(await s(), "At 191 logos: 1.10 h/week of support (assumes 0.15 tickets per logo per month, 10 minutes each).");
  await page.locator("input[name=mode][value=aftertax]").check();
  assert.ok((await s()).startsWith("At 318 logos: 1.83 h/week"));
  const cav = await page.locator("[data-testid=model-caveats]").innerText();
  for (const w of ["prepay", "constant", "assumption"]) assert.ok(cav.includes(w), w);
  assert.deepEqual([errors, reqs], [[], []]);
  await context.close();
});
