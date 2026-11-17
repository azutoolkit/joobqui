import { test } from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const { afterTax } = require("../tax.js");
const { logosForTarget, ownerDraw } = require("../model.js");

const PLAN_249 = { monthlyPrice: 249 };

test("logosForTarget with a takeHome function", () => {
  const takeHome = (d) => afterTax(12 * d, { entity: "llc" }).net / 12;
  const n = logosForTarget(PLAN_249, takeHome);
  assert.ok(n > 114);
  assert.ok(takeHome(ownerDraw(n, PLAN_249)) >= 25000);
  assert.ok(takeHome(ownerDraw(n - 1, PLAN_249)) < 25000);
  assert.equal(logosForTarget(PLAN_249), 114);
  assert.equal(logosForTarget({ ...PLAN_249, target: 25000 }), 114);
});
