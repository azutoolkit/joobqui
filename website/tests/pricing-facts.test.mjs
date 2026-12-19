// The catalog is frozen: nothing is sold, and only the legal texts still print its amounts (src/legal/legal-config.mjs).
// The site's own copy types no amount at all.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import generated from '../src/data/catalog.generated.mjs';
import { pricingFacts, usd } from '../src/lib/pricing-facts.mjs';

const read = (path) => readFileSync(new URL(path, import.meta.url), 'utf8');
const catalog = JSON.parse(read('../../catalog/pricing.json'));

test('the generated copy equals catalog/pricing.json', () => assert.deepEqual(generated, catalog));

test('usd formats whole dollars with separators and keeps real cents', () => {
  assert.equal(usd(7900), '$79');
  assert.equal(usd(478800), '$4,788');
  assert.equal(usd(7950), '$79.50');
});

test('usd refuses what is not a whole, non-negative number of cents', () => {
  assert.equal(usd(7905), '$79.05');
  for (const bad of [7950.5, -50, NaN, '7900']) assert.throws(() => usd(bad), RangeError);
});

test('the frozen catalog still gives the amounts the legal texts print', () => {
  // The cap on extra Pro deployments is null (no cap); nothing on the website prints it.
  const cap = catalog.tiers.pro.extra_deployment.max;
  assert.deepEqual(pricingFacts(catalog), {
    pro: { monthly: '$149', yearly: '$1,490', extraMonthly: '$75', extraYearly: '$750', extraMax: cap === null ? null : String(cap), extraTotal: cap === null ? null : String(1 + cap), deployments: '1', deploymentsLabel: '1 deployment', seats: 'Unlimited', sso: false },
    enterprise: { monthlyEquivalent: '$750', yearly: '$9,000', deployments: '100', deploymentsLabel: '100 deployments', seats: 'Unlimited', sso: true },
  });
});

const changed = (mutate) => {
  const copy = structuredClone(catalog);
  mutate(copy);
  return copy;
};

test('an annual price that is not a whole number of cents a month is refused, not rounded', () => {
  assert.throws(() => pricingFacts(changed((c) => (c.tiers.enterprise.prices.yearly.cents = 478801))), RangeError);
});

test('the deployment and seat labels follow the catalog', () => {
  const facts = pricingFacts(changed((c) => ((c.tiers.pro.limits.deployments = 2), (c.tiers.pro.limits.seats = 5))));
  assert.equal(facts.pro.deploymentsLabel, '2 deployments');
  assert.equal(facts.pro.seats, '5');
});

test('no data file of the site types an amount of money, and none reads the catalog', () => {
  for (const name of ['pricing', 'faq', 'home', 'pages', 'comparison', 'enterprise-ready', 'benchmarks', 'site.config']) {
    const source = read(`../src/data/${name}.ts`);
    assert.deepEqual(source.match(/\$(?!0\b)\d[\d,]*/g), null, `${name}.ts types an amount`);
    assert.doesNotMatch(source, /from '[^']*(catalog\.generated|pricing-facts)/, `${name}.ts reads the price catalog`);
  }
});

test('the unused placeholder badge is gone', () => {
  assert.doesNotMatch(read('../src/data/pricing.ts') + read('../src/components/PricingCards.astro'), /placeholder/i);
});
