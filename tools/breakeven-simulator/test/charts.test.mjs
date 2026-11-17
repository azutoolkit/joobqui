import { test } from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";
const require = createRequire(import.meta.url);
const { waterfall, trajectory } = require("../charts.js"), { projection } = require("../model.js");
const count = (s, re) => (s.match(re) || []).length;
const steps = [{ label: "Gross MRR", value: 1234.5 }, { label: "Fees", value: -200 }, { label: "Opex", value: -125 }, { label: "Owner pay", value: 909.5 }];
test("waterfall: bars, classes, titles", () => {
  const svg = waterfall(steps);
  assert.equal(count(svg, /<rect[^>]*class="[^"]*\bbar\b/g), 4);
  assert.equal(count(svg, /<rect[^>]*class="[^"]*\bneg\b/g), 2);
  assert.match(svg, /<title>Gross MRR: \$1,234\.50<\/title>/);
  assert.match(svg, /<title>Fees:[^<]*\$200\.00<\/title>/);
});
test("waterfall: escapes labels; empty is safe", () => {
  const svg = waterfall([{ label: "<b>&", value: 1 }]);
  assert.ok(!svg.includes("<b>") && !/&(?!amp;|lt;|gt;|quot;|#)/.test(svg) && svg.includes("&lt;b&gt;&amp;"));
  assert.equal(count(waterfall([]), /<rect/g), 0); assert.match(waterfall([]), /<svg/);
});
const pts = (svg, cls) => {
  const m = svg.match(new RegExp(`<polyline[^>]*class="[^"]*\\b${cls}\\b[^>]*>`));
  assert.ok(m, cls);
  return m[0].match(/points="([^"]*)"/)[1].trim().split(/\s+/).map((p) => p.split(",").map(Number));
};
for (const [name, inputs] of [["defaults", {}], ["negative cash", { setupCost: 1e6 }]]) {
  test(`trajectory: ${name}`, () => {
    const rows = projection(inputs).rows, svg = trajectory(rows);
    const [, , w, h] = svg.match(/viewBox="([^"]+)"/)[1].split(/\s+/).map(Number);
    for (const cls of ["mrr", "cash"]) {
      const p = pts(svg, cls);
      assert.equal(p.length, 24);
      for (const [x, y] of p) assert.ok(Number.isFinite(x) && Number.isFinite(y) && x >= 0 && x <= w && y >= 0 && y <= h, `${cls} ${x},${y}`);
    }
  });
}
test("trajectory: empty rows do not throw", () => { assert.match(trajectory([]), /<svg/); });
