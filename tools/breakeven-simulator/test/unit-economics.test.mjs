import { test } from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const { DEFAULTS, round2, unitEconomics, mrr, ownerDraw, day1Cash, breakEvenLogos, logosForTarget } = require("../model.js");

const PLAN_249 = { monthlyPrice: 249 };

test("new defaults: 149 list price, derived by hand", () => {
  // annual price 1490; ARPU = 0.6*149 + 0.4*1490/12 = 89.4 + 49.6667 = 139.0667
  // fees: monthly 0.05*149 + 0.5 = 7.95; annual 0.05*1490 + 0.5 = 74.5 + 0.5 = 75.00
  // blended fee = 0.6*7.95 + 0.4*75/12 = 4.77 + 2.5 = 7.27; net = 139.0667 - 7.27 = 131.7967
  // logos for target = (25000 + 125) / 131.7967 = 190.6 -> 191
  assert.equal(DEFAULTS.monthlyPrice, 149);
  const u = unitEconomics();
  assert.equal(round2(u.annualPrice), 1490);
  assert.equal(round2(u.arpu), 139.07);
  assert.equal(round2(u.feeMonthly), 7.95);
  assert.equal(round2(u.feeAnnual), 75);
  assert.equal(round2(u.blendedFee), 7.27);
  assert.equal(round2(u.net), 131.8);
  assert.equal(logosForTarget(), 191);
  assert.equal(breakEvenLogos(), 1);
});

test("249 scenario gives the baseline unit economics to the cent", () => {
  const u = unitEconomics(PLAN_249);
  assert.equal(round2(u.annualPrice), 2490);
  assert.equal(round2(u.arpu), 232.4);
  assert.equal(round2(u.blendedFee), 11.94);
  assert.equal(round2(u.net), 220.46);
  assert.equal(Math.round(u.margin * 10000) / 10000, 0.9486);
});

test("monthly and annual fees follow the fee formula", () => {
  const u = unitEconomics(PLAN_249);
  assert.equal(round2(u.feeMonthly), 12.95);
  assert.equal(round2(u.feeAnnual), 125);
});

test("114 logos reach the owner draw target, 113 do not", () => {
  assert.equal(round2(mrr(114, PLAN_249)), 26493.6);
  assert.equal(round2(ownerDraw(114, PLAN_249)), 25007.82);
  assert.ok(ownerDraw(113, PLAN_249) < DEFAULTS.target);
});

test("day-1 cash for 10 logos includes annual prepayments", () => {
  assert.equal(round2(day1Cash(10, PLAN_249)), 10876.3);
});

test("a 10% reserve scales the owner draw by 0.9", () => {
  const base = ownerDraw(114, PLAN_249);
  const reserved = ownerDraw(114, { ...PLAN_249, reservePct: 0.1 });
  assert.equal(round2(reserved), round2(base * 0.9));
});

test("with no annual share the ARPU is the monthly price", () => {
  assert.equal(round2(unitEconomics({ ...PLAN_249, annualShare: 0 }).arpu), 249);
});

test("partial inputs fall back to defaults for the rest", () => {
  assert.equal(round2(unitEconomics({ monthlyPrice: 249 }).net), 220.46);
  assert.equal(round2(ownerDraw(114, PLAN_249)), 25007.82);
});
