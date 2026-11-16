import { test } from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const model = require("../model.js");
const { ownerDraw } = model;
const { breakEvenLogos, logosForTarget } = model;

const PLAN_249 = { monthlyPrice: 249 };

test("defaults: one logo covers the fixed opex", () => {
  assert.equal(breakEvenLogos(), 1);
  assert.equal(breakEvenLogos({}), 1);
});

test("zero fixed opex needs zero logos", () => {
  assert.equal(breakEvenLogos({ fixedOpex: 0 }), 0);
});

test("break-even is the smallest n with n * net >= fixedOpex", () => {
  // 249 plan, no annual: net = 249 - (0.05 * 249 + 0.5) = 236.05
  assert.equal(breakEvenLogos({ ...PLAN_249, annualShare: 0, fixedOpex: 236.05 }), 1);
  assert.equal(breakEvenLogos({ ...PLAN_249, annualShare: 0, fixedOpex: 236.06 }), 2);
  assert.equal(breakEvenLogos({ ...PLAN_249, annualShare: 0, fixedOpex: 1000 }), 5);
});

test("249 scenario: 114 logos for a 25,000 owner draw", () => {
  assert.equal(logosForTarget(PLAN_249), 114);
  assert.equal(logosForTarget({ ...PLAN_249, target: 25000 }), 114);
});

for (const inputs of [{ monthlyPrice: 149 }, { monthlyPrice: 399 }, { ...PLAN_249, reservePct: 0.2 }]) {
  test(`draw(n) >= target > draw(n-1) for ${JSON.stringify(inputs)}`, () => {
    const n = logosForTarget(inputs);
    assert.ok(Number.isInteger(n) && n >= 1);
    assert.ok(ownerDraw(n, inputs) >= 25000);
    assert.ok(ownerDraw(n - 1, inputs) < 25000);
  });
}

test("a bigger reserve or lower price needs more logos", () => {
  assert.ok(logosForTarget({ ...PLAN_249, reservePct: 0.2 }) > 114);
  assert.ok(logosForTarget({ monthlyPrice: 149 }) > 114);
  assert.ok(logosForTarget({ monthlyPrice: 399 }) < 114);
});

test("when net per logo is not positive both solvers return Infinity", () => {
  assert.equal(breakEvenLogos({ feePct: 1 }), Infinity);
  assert.equal(logosForTarget({ feePct: 1 }), Infinity);
});
