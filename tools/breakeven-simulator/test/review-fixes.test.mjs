import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";
import { pathToFileURL, fileURLToPath } from "node:url";
const require = createRequire(import.meta.url);
const { chromium } = require("playwright");
const M = require("../model.js"), T = require("../tax.js");
const URL_ = pathToFileURL(fileURLToPath(new URL("../index.html", import.meta.url))).href;
const PLAN_249 = { monthlyPrice: 249 };
const llc = (draw) => T.afterTax(12 * draw, { entity: "llc" }).net / 12;
let browser; before(async () => { browser = await chromium.launch(); }); after(() => browser?.close());

test("monthsToTarget judges the target on take-home when one is given", () => {
  const months = M.monthsToTarget(PLAN_249, 120, llc);
  const rows = M.projection(PLAN_249, 120).rows;
  assert.ok(months > M.monthsToTarget(PLAN_249));
  assert.ok(llc(M.ownerDraw(rows[months - 1].logos, PLAN_249)) >= 25000);
  assert.ok(llc(M.ownerDraw(rows[months - 2].logos, PLAN_249)) < 25000);
});

test("sensitivityMatrix passes take-home to every cell", () => {
  const m = M.sensitivityMatrix({}, [249, 399], [0.015], llc);
  assert.deepEqual(m.cells[0], [M.monthsToTarget({ monthlyPrice: 249 }, 120, llc), M.monthsToTarget({ monthlyPrice: 399 }, 120, llc)]);
});

test("page: the Mode B matrix answers the after-tax question; the support limit line is visible", async () => {
  const page = await (await browser.newContext()).newPage();
  await page.goto(URL_);
  const cell = () => page.locator("#matrix tbody tr").nth(2).locator("td").nth(2).innerText();
  assert.equal((await cell()).trim(), "30 mo");
  await page.locator("input[name=mode][value=aftertax]").check();
  assert.equal((await cell()).trim(), `${M.monthsToTarget(PLAN_249, 120, llc)} mo`);
  const stroke = await page.locator("#support .limit").evaluate((el) => getComputedStyle(el).stroke);
  assert.notEqual(stroke, "none");
  await page.context().close();
});
