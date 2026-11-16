import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
import { pathToFileURL, fileURLToPath } from "node:url";
const require = createRequire(import.meta.url);
const { snapshot, toJson, toMarkdown } = require("../export.js"), S = require("../model.js"), T = require("../tax.js");
const { chromium } = require("playwright");
const URL_ = pathToFileURL(fileURLToPath(new URL("../index.html", import.meta.url))).href;
const base = (o = {}) => ({ inputs: { ...S.DEFAULTS, ...o.inputs }, mode: "pretax", entity: "llc", salaryShare: 0.4, ...o.rest });
const snap = (o) => snapshot(base(o), S, T);
test("snapshot: defaults (Mode A)", () => {
  const s = snap(), r = s.results;
  assert.deepEqual([s.version, s.generatedFor, s.taxYear], [1, "JoobQ break-even simulator", 2025]);
  assert.deepEqual([r.breakEvenLogos, r.logosForTarget, r.takeHome, r.mrr, r.ownerDraw], [r.breakEvenLogos, 114, null, 26493.6, 25007.82]);
  assert.deepEqual([r.arpu, r.blendedFee, r.net], [232.4, 11.94, 220.46]);
  assert.deepEqual(s.state, base());
});
test("snapshot: Mode B LLC", () => {
  const s = snap({ rest: { mode: "aftertax" } });
  assert.equal(s.results.takeHome, 25036.34); assert.equal(s.results.logosForTarget, 190);
});
test("snapshot: price follows inputs", () => {
  const s = snap({ inputs: { monthlyPrice: 199 } });
  assert.equal(s.results.arpu, S.round2(S.unitEconomics({ monthlyPrice: 199 }).arpu));
  assert.notEqual(s.results.logosForTarget, 114);
});
test("toJson round-trips", () => {
  const s = snap(), parsed = JSON.parse(toJson(s));
  assert.deepEqual(parsed, JSON.parse(JSON.stringify(s))); assert.deepEqual(parsed.state.inputs, s.state.inputs);
  assert.match(toJson(s), /\n {2}"/);
});
test("toMarkdown: table, assumptions, disclaimer", () => {
  const md = toMarkdown(snap());
  assert.match(md, /^# .+/m);
  for (const row of ["Monthly price", "ARPU", "Fee", "Net contribution", "Margin", "Break-even logos", "Logos for target", "MRR at target", "Owner draw"]) assert.match(md, new RegExp(`^\\|.*${row}.*\\|`, "mi"), row);
  for (const v of ["$232.40", "$11.94", "$220.46", "94.86%", "114", "$26,493.60", "$25,007.82"]) assert.ok(md.includes(v), v);
  assert.match(md, /^#+ Assumptions/m);
  for (const k of Object.keys(S.DEFAULTS)) assert.ok(md.includes(k), k);
  assert.ok(!md.includes("Estimate, not tax advice."));
  const b = toMarkdown(snap({ rest: { mode: "aftertax" } }));
  assert.ok(b.includes("Estimate, not tax advice.") && b.includes("$25,036.34") && b.includes("190"));
});
let browser; before(async () => { browser = await chromium.launch(); }); after(() => browser?.close());
async function download(id) {
  const context = await browser.newContext(), page = await context.newPage(), errors = [];
  page.setDefaultTimeout(3000); page.on("pageerror", (e) => errors.push(String(e)));
  await page.goto(URL_);
  const [d] = await Promise.all([page.waitForEvent("download"), page.locator(id).click()]);
  const out = [d.suggestedFilename(), readFileSync(await d.path(), "utf8"), errors]; await context.close(); return out;
}
test("page: JSON download", async () => {
  const [name, text, errors] = await download("#export-json");
  assert.equal(name, "joobq-breakeven.json"); assert.equal(JSON.parse(text).results.logosForTarget, 114); assert.deepEqual(errors, []);
});
test("page: Markdown download", async () => {
  const [name, text, errors] = await download("#export-md");
  assert.equal(name, "joobq-breakeven.md"); assert.ok(text.includes("$25,007.82")); assert.deepEqual(errors, []);
});
