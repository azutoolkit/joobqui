import assert from 'node:assert/strict';
import { test } from 'node:test';
import { formatNet, MAX_RESULT_CENTS, parseAmount, parseCount, roi } from '../src/lib/roi.mjs';

const prices = { monthlyCents: 14900, yearlyCents: 149000 };
const base = { licenceCents: 27000, containers: 6, containerCents: 8500, containersAfter: 6, billing: 'yearly' };

test('parseAmount reads dollars as whole cents', () => {
  const cases = [['85', 8500], ['85.5', 8550], ['1,200', 120000], [' $99 ', 9900], ['$ 50', 5000], ['1.005', 101], ['1.004', 100], ['100000000', 10000000000]];
  for (const [text, cents] of cases) assert.equal(parseAmount(text), cents, text);
});

test('parseAmount refuses what is not a usable amount', () => {
  for (const bad of ['', '  ', 'abc', '-5', 'Infinity', '100000000.01', '1e999']) assert.equal(parseAmount(bad), null, bad);
});

test('parseCount reads whole non-negative integers only', () => {
  assert.equal(parseCount('6'), 6);
  assert.equal(parseCount('0'), 0);
  assert.equal(parseCount('100000'), 100000);
  for (const bad of ['', '6.5', '-1', '100001', 'six']) assert.equal(parseCount(bad), null, bad);
});

test('roi is null when nothing was entered', () => {
  const empty = { licenceCents: null, containers: null, containerCents: null, containersAfter: null, billing: 'yearly' };
  assert.equal(roi(empty, prices), null);
  assert.equal(roi({ ...empty, containers: 6 }, prices), null);
  assert.equal(roi({ ...empty, containerCents: 8500 }, prices), null);
});

test('yearly billing: 270.00 licence, 6 containers at 85.00, kept at 6', () => {
  // joobqCost = round(149000 / 12) = 12417; net = 27000 + 0 - 12417 = 14583; netYearly = 12 * 27000 - 149000 = 175000
  assert.deepEqual(roi(base, prices), {
    tooLarge: false, licenceSaved: 27000, computeBefore: 51000, computeAfter: 51000, computeSaved: 0, joobqCost: 12417, net: 14583, netYearly: 175000,
  });
});

test('consolidating 6 containers to 2 saves 4 * 8500', () => {
  // computeSaved = 51000 - 17000 = 34000; net = 27000 + 34000 - 12417 = 48583
  const r = roi({ ...base, containersAfter: 2 }, prices);
  assert.equal(r.computeAfter, 17000);
  assert.equal(r.computeSaved, 34000);
  assert.equal(r.net, 48583);
});

test('more containers after than before is a negative saving', () => {
  // computeSaved = 6 * 8500 - 8 * 8500 = -17000
  assert.equal(roi({ ...base, containersAfter: 8 }, prices).computeSaved, -17000);
});

test('monthly billing with no licence entered is a cost', () => {
  // net = 0 + 0 - 14900 = -14900; netYearly = 12 * -14900 = -178800
  const r = roi({ ...base, licenceCents: null, billing: 'monthly' }, prices);
  assert.equal(r.joobqCost, 14900);
  assert.equal(r.net, -14900);
  assert.equal(r.netYearly, -178800);
});

test('missing containers count as no compute, and null after means unchanged', () => {
  const r = roi({ ...base, containers: null, containersAfter: 3 }, prices);
  assert.deepEqual([r.computeBefore, r.computeAfter, r.computeSaved], [0, 0, 0]);
});

test('roi refuses an unknown billing value and bad prices', () => {
  assert.throws(() => roi({ ...base, billing: 'weekly' }, prices), RangeError);
  for (const bad of [0, -1, 1.5, NaN, '14900']) {
    assert.throws(() => roi(base, { ...prices, monthlyCents: bad }), RangeError);
    assert.throws(() => roi(base, { ...prices, yearlyCents: bad }), RangeError);
  }
});

test('roi answers tooLarge, with no figures, when a figure would pass MAX_RESULT_CENTS', () => {
  assert.equal(MAX_RESULT_CENTS, Number.MAX_SAFE_INTEGER);
  // The largest accepted input: 100,000 containers at $100,000,000, all consolidated away, plus a $100,000,000 licence.
  // computeSaved = 1e15 is safe, but netYearly = 12 * (1e10 + 1e15) is not.
  const huge = { licenceCents: 10_000_000_000, containers: 100_000, containerCents: 10_000_000_000, containersAfter: 0 };
  for (const billing of ['monthly', 'yearly']) {
    assert.deepEqual(roi({ ...huge, billing }, prices), { tooLarge: true }, billing);
  }
});

test('the largest accepted input that stays safe still gets figures', () => {
  // computeBefore = computeAfter = 1e15 (safe), computeSaved = 0, netYearly = 12 * 1e10 - 149000
  const r = roi({ licenceCents: 10_000_000_000, containers: 100_000, containerCents: 10_000_000_000, containersAfter: 100_000, billing: 'yearly' }, prices);
  assert.equal(r.tooLarge, false);
  assert.equal(r.netYearly, 120_000_000_000 - 149000);
  assert.doesNotThrow(() => formatNet(r.netYearly));
});

test('formatNet prints the absolute amount with a tone', () => {
  assert.deepEqual(formatNet(14583), { text: '$145.83', tone: 'saving' });
  assert.deepEqual(formatNet(-14900), { text: '$149', tone: 'cost' });
  assert.deepEqual(formatNet(0), { text: '$0', tone: 'even' });
});
