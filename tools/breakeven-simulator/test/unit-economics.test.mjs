import { test } from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const { DEFAULTS, round2, unitEconomics, mrr, ownerDraw, day1Cash } = require("../model.js");

test("defaults give the baseline unit economics to the cent", () => {
  const u = unitEconomics();
  assert.equal(round2(u.annualPrice), 2490);
  assert.equal(round2(u.arpu), 232.4);
  assert.equal(round2(u.blendedFee), 11.94);
  assert.equal(round2(u.net), 220.46);
  assert.equal(Math.round(u.margin * 10000) / 10000, 0.9486);
});

test("monthly and annual fees follow the fee formula", () => {
  const u = unitEconomics();
  assert.equal(round2(u.feeMonthly), 12.95);
  assert.equal(round2(u.feeAnnual), 125);
});

test("114 logos reach the owner draw target, 113 do not", () => {
  assert.equal(round2(mrr(114)), 26493.6);
  assert.equal(round2(ownerDraw(114)), 25007.82);
  assert.ok(ownerDraw(113) < DEFAULTS.target);
});

test("day-1 cash for 10 logos includes annual prepayments", () => {
  assert.equal(round2(day1Cash(10)), 10876.3);
});

test("a 10% reserve scales the owner draw by 0.9", () => {
  const base = ownerDraw(114);
  const reserved = ownerDraw(114, { reservePct: 0.1 });
  assert.equal(round2(reserved), round2(base * 0.9));
});

test("with no annual share the ARPU is the monthly price", () => {
  assert.equal(round2(unitEconomics({ annualShare: 0 }).arpu), 249);
});

test("partial inputs fall back to defaults", () => {
  assert.equal(round2(unitEconomics({ monthlyPrice: 249 }).net), 220.46);
  assert.equal(round2(ownerDraw(114, {})), 25007.82);
});
