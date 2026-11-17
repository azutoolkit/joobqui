import { test } from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const M = require("../model.js");
const { DEFAULTS, projection, ownerDraw, round2 } = M;
const PLAN_249 = { monthlyPrice: 249 };
const slow = (m) => (m === null ? Infinity : m);

test("new DEFAULTS are the support assumptions", () => {
  assert.equal(DEFAULTS.ticketsPerLogoPerMonth, 0.15);
  assert.equal(DEFAULTS.minutesPerTicket, 10);
});

test("monthsToTarget(249 scenario) is the first month meeting the target", () => {
  const m = M.monthsToTarget(PLAN_249);
  const { rows } = projection(PLAN_249, 120);
  assert.equal(m, 30);
  assert.ok(ownerDraw(rows[m - 1].logos, PLAN_249) >= 25000);
  assert.ok(ownerDraw(rows[m - 2].logos, PLAN_249) < 25000);
});

test("monthsToTarget is null when churn caps logos below the target", () => {
  assert.equal(M.monthsToTarget({ ...PLAN_249, churn: 0.05, visitors: 1000 }), null);
});

test("monthsToTarget is null when maxMonths is too small", () => {
  assert.equal(M.monthsToTarget(PLAN_249, 29), null);
  assert.equal(M.monthsToTarget(PLAN_249, 30), 30);
});

test("target met in month 1 with a huge funnel", () => {
  assert.equal(M.monthsToTarget({ ...PLAN_249, visitors: 1e6 }), 1);
});

test("sensitivityMatrix shape and echo", () => {
  const prices = [149, 249, 349], churns = [0.01, 0.03];
  const r = M.sensitivityMatrix({}, prices, churns);
  assert.deepEqual(r.prices, prices);
  assert.deepEqual(r.churns, churns);
  assert.equal(r.cells.length, churns.length);
  r.cells.forEach((row) => assert.equal(row.length, prices.length));
});

test("each cell equals monthsToTarget for its price and churn", () => {
  const prices = [149, 249, 349], churns = [0.005, 0.015, 0.03];
  const { cells } = M.sensitivityMatrix({ visitors: 3000 }, prices, churns);
  churns.forEach((c, ci) => prices.forEach((p, pi) => {
    assert.equal(cells[ci][pi], M.monthsToTarget({ visitors: 3000, monthlyPrice: p, churn: c }));
  }));
});

test("higher price never slower, higher churn never faster (null is slowest)", () => {
  const prices = [99, 149, 249, 349], churns = [0.005, 0.015, 0.03, 0.05];
  const { cells } = M.sensitivityMatrix({}, prices, churns);
  cells.forEach((row) => row.slice(1).forEach((v, i) => assert.ok(slow(v) <= slow(row[i]))));
  for (let c = 1; c < churns.length; c++) {
    cells[c].forEach((v, p) => assert.ok(slow(v) >= slow(cells[c - 1][p])));
  }
});

test("supportHoursPerWeek with defaults", () => {
  assert.equal(round2(M.supportHoursPerWeek(114, {})), 0.66);
  assert.equal(round2(M.supportHoursPerWeek(150, {})), 0.87);
  assert.ok(M.supportHoursPerWeek(114, {}) < 1 && M.supportHoursPerWeek(150, {}) < 1);
});

test("supportHoursPerWeek is 0 at 0 logos, linear, and scales with minutes per ticket", () => {
  assert.equal(M.supportHoursPerWeek(0, {}), 0);
  assert.ok(Math.abs(M.supportHoursPerWeek(200, {}) - 2 * M.supportHoursPerWeek(100, {})) < 1e-9);
  const base = M.supportHoursPerWeek(100, {});
  assert.ok(Math.abs(M.supportHoursPerWeek(100, { minutesPerTicket: 30 }) - 3 * base) < 1e-9);
});
