import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { validate } from './catalog.mjs';

const real = () => JSON.parse(readFileSync(new URL('../catalog/pricing.json', import.meta.url), 'utf8'));
const errors = (mutate) => {
  const catalog = real();
  mutate(catalog);
  return validate(catalog);
};

test('the committed catalog is valid', () => assert.deepEqual(validate(real()), []));

test('it holds the five Stripe prices the portal sells', () => {
  const { tiers } = real();
  const keys = [
    ...Object.values(tiers).flatMap((t) => Object.values(t.prices).map((p) => p.lookup_key)),
    ...Object.values(tiers.pro.extra_deployment.prices).map((p) => p.lookup_key),
  ];
  assert.deepEqual(keys.sort(), ['enterprise_yearly', 'pro_extra_deployment_monthly', 'pro_extra_deployment_yearly', 'pro_monthly', 'pro_yearly']);
});

test('a missing lookup key is refused', () => {
  const found = errors((c) => delete c.tiers.pro.prices.monthly.lookup_key);
  assert.match(found.join('\n'), /pro\.monthly.*lookup_key/);
});

test('a lookup key used twice is refused', () => {
  const found = errors((c) => (c.tiers.pro.prices.yearly.lookup_key = 'pro_monthly'));
  assert.match(found.join('\n'), /pro_monthly.*twice/);
});

test('an amount that is not whole cents is refused', () => {
  const found = errors((c) => (c.tiers.pro.prices.monthly.cents = 79.5));
  assert.match(found.join('\n'), /pro\.monthly.*cents/);
});

test('a yearly price that does not beat twelve months is refused', () => {
  const found = errors((c) => (c.tiers.pro.prices.yearly.cents = 7900 * 12));
  assert.match(found.join('\n'), /pro.*yearly.*12/);
});

test('an add-on price for an interval the tier does not sell is refused', () => {
  const found = errors((c) => delete c.tiers.pro.prices.yearly);
  assert.match(found.join('\n'), /extra_deployment.*yearly/);
});

test('the extra-deployment cap is null or a positive integer', () => {
  assert.deepEqual(errors((c) => (c.tiers.pro.extra_deployment.max = null)), []);
  assert.deepEqual(errors((c) => (c.tiers.pro.extra_deployment.max = 3)), []);
  for (const bad of [0, -1, 1.5, '3']) assert.match(errors((c) => (c.tiers.pro.extra_deployment.max = bad)).join('\n'), /max/);
});

test('a malformed catalog is reported, never thrown', () => {
  for (const bad of [null, {}, { tiers: {} }, { tiers: { pro: null } }, { tiers: { pro: { prices: [] } } }]) {
    assert.ok(validate(bad).length > 0, JSON.stringify(bad));
  }
});

test('a tier needs prices and limits', () => {
  assert.match(errors((c) => delete c.tiers.pro.prices).join('\n'), /pro: prices is required/);
  assert.match(errors((c) => (c.tiers.pro.prices = {})).join('\n'), /pro: prices is required/);
  assert.match(errors((c) => delete c.tiers.pro.limits).join('\n'), /pro: limits is required/);
  assert.match(errors((c) => (c.tiers.pro.limits.deployments = 0)).join('\n'), /deployments/);
  assert.match(errors((c) => (c.tiers.pro.limits.sso = 'no')).join('\n'), /sso/);
});

test('the add-on yearly price must beat twelve months too', () => {
  const found = errors((c) => (c.tiers.pro.extra_deployment.prices.yearly.cents = 4900 * 12));
  assert.match(found.join('\n'), /extra_deployment.*12/);
});

test('a lookup key must start with its tier', () => {
  assert.match(errors((c) => (c.tiers.pro.prices.monthly.lookup_key = 'team_monthly')).join('\n'), /starting with pro_/);
});

test('the command line exits 0 on the committed catalog, 2 on an unknown command', () => {
  const run = (arg) => spawnSync(process.execPath, [new URL('./catalog.mjs', import.meta.url).pathname, arg], { encoding: 'utf8' });
  assert.equal(run('validate').status, 0);
  assert.equal(run('nope').status, 2);
});
