import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";
import { pathToFileURL, fileURLToPath } from "node:url";
const require = createRequire(import.meta.url);
const { chromium } = require("playwright");
const M = require("../model.js"), T = require("../tax.js"), C = require("../charts.js"), E = require("../export.js");
const URL_ = pathToFileURL(fileURLToPath(new URL("../index.html", import.meta.url))).href;
let browser; before(async () => { browser = await chromium.launch(); }); after(() => browser?.close());

test("waterfall shows each amount as text, not only in a tooltip", () => {
  const svg = C.waterfall([{ label: "Gross MRR", value: 1000 }, { label: "Fees", value: -50 }, { label: "Owner pay", value: 950 }]);
  const values = [...svg.matchAll(/<text[^>]*class="[^"]*\bvalue\b[^"]*"[^>]*>([^<]*)</g)].map((m) => m[1]);
  assert.deepEqual(values, ["$1,000.00", "-$50.00", "$950.00"]);
});

test("trajectory marks zero cash and labels the last values", () => {
  const svg = C.trajectory(M.projection({ setupCost: 50000 }).rows);
  assert.match(svg, /<line[^>]*class="[^"]*\bzero\b/);
  assert.equal([...svg.matchAll(/<text[^>]*class="[^"]*\bend\b/g)].length, 2);
});

test("markdown labels the owner draw as pre-tax", () => {
  const state = { inputs: { ...M.DEFAULTS }, mode: "aftertax", entity: "llc", salaryShare: 0.4 };
  assert.match(E.toMarkdown(E.snapshot(state, M, T)), /Owner draw \(pre-tax\)/);
});

test("page: support bars ascend without duplicates; matrix cells do not wrap; no sideways scroll on a phone", async () => {
  const page = await (await browser.newContext({ viewport: { width: 375, height: 800 } })).newPage();
  await page.goto(URL_);
  const logos = async () => (await page.locator("#support rect.bar title").allTextContents()).map((t) => Number(t.match(/[\d,]+/)[0].replace(",", "")));
  for (const price of [149, 399]) {
    await page.locator("#monthlyPrice").fill(String(price));
    await page.locator("#monthlyPrice").dispatchEvent("input");
    const counts = await logos();
    assert.deepEqual(counts, [...new Set(counts)].sort((a, b) => a - b));
  }
  assert.equal(await page.locator("#matrix td").first().evaluate((el) => getComputedStyle(el).whiteSpace), "nowrap");
  assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= document.documentElement.clientWidth));
  const size = await page.locator("#waterfall svg text").first().evaluate((el) => el.getBoundingClientRect().height);
  assert.ok(size >= 9, `chart text is ${size}px tall on a phone`);
  await page.context().close();
});
