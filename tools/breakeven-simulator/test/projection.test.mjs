import { test } from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const { projection, round2 } = require("../model.js");
const PLAN_249 = { monthlyPrice: 249 };
const near = (a, b, eps = 1e-6) => assert.ok(Math.abs(a - b) < eps, `${a} != ${b}`);

test("249 scenario: 24 rows and month 1 by hand", () => {
  // signups 4000*.04*.03 = 4.8; monthly 4.8*.6*236.05 = 679.824; annual 4.8*.4*2365 = 4540.8; minus 125
  const { rows, paybackMonth } = projection(PLAN_249, 24);
  assert.equal(rows.length, 24);
  const r = rows[0];
  assert.equal(r.month, 1);
  assert.equal(round2(r.signups), 4.8);
  assert.equal(round2(r.logos), 4.8);
  assert.equal(round2(r.cashIn), 5095.62);
  assert.equal(round2(r.cumulativeCash), 4970.62);
  assert.equal(paybackMonth, 1);
});

test("zero churn grows logos linearly", () => {
  const { rows } = projection({ ...PLAN_249, churn: 0 }, 24);
  rows.forEach((r) => near(r.logos, 4.8 * r.month));
});

test("churn caps logos at signups / churn", () => {
  const { rows } = projection(PLAN_249, 600);
  rows.forEach((r) => assert.ok(r.logos <= 4.8 / 0.015 + 1e-9));
  assert.ok(rows[599].logos > 319.9);
});

test("renewal appears in month 13 only (churn 0)", () => {
  const { rows } = projection({ ...PLAN_249, churn: 0 }, 24);
  // m12: 34.56*236.05 + 4540.8 - 125 = 12573.688 ; m13 adds a renewal of 4540.8
  // m13: 37.44*236.05 + 2*4540.8 - 125 = 17794.312
  assert.equal(round2(rows[11].cashIn), 12573.69);
  assert.equal(round2(rows[12].cashIn), 17794.31);
});

test("no visitors: no logos, only opex, never pays back", () => {
  const { rows, paybackMonth } = projection({ visitors: 0 }, 24);
  rows.forEach((r) => {
    assert.equal(r.logos, 0);
    assert.equal(r.cashIn, -125);
  });
  assert.equal(paybackMonth, null);
});

test("mrr is logos times arpu (232.40)", () => {
  const { rows } = projection(PLAN_249, 24);
  rows.forEach((r) => near(r.mrr, r.logos * 232.4));
});

test("large setup cost delays payback: cash >= 0 at it, < 0 the month before", () => {
  const { rows, paybackMonth } = projection({ ...PLAN_249, visitors: 400, setupCost: 20000 }, 120);
  assert.ok(paybackMonth > 1);
  assert.ok(rows[paybackMonth - 1].cumulativeCash >= 0);
  assert.ok(rows[paybackMonth - 2].cumulativeCash < 0);
});
