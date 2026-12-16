import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { test } from 'node:test';

// Source scans: the cards are data in pricing.ts and comparison.ts. JoobQ, JoobQ Pro and JoobQUI are free and open
// source (MIT), so these pin what the copy must say and the commercial claims it must never bring back.
const read = (path) => readFileSync(new URL(path, import.meta.url), 'utf8');
const pricing = read('../src/data/pricing.ts');
const copy = ['pricing.ts', 'comparison.ts', 'faq.ts', 'home.ts', 'enterprise-ready.ts', 'site.config.ts', 'pages.ts', 'benchmarks.ts', 'sdks.ts', 'showcase.ts', 'console-preview.ts', 'features.ts']
  .map((file) => [file, read(`../src/data/${file}`)]);

test('the pricing page says the software is free and MIT licensed', () => {
  assert.match(pricing, /title: 'Free and open source'/);
  assert.match(pricing, /MIT License/);
});

test('every card is free: no amount but $0', () => {
  const prices = [...pricing.matchAll(/\n    price: '([^']*)'/g)].map((m) => m[1]);
  assert.ok(prices.length >= 3);
  assert.deepEqual([...new Set(prices)], ['$0']);
  for (const [file, text] of copy) assert.doesNotMatch(text.replace(/\$0\b/g, ''), /\$\d/, `${file} prints an amount`);
});

test('no copy sells anything: no trial, tiers, sales contact or licence portal', () => {
  const sold = /\btrial\b|Enterprise (?:tier|plan|licen[cs]e)|Contact sales|sales@|app\.joobq\.io|Pro key|licence check-in|license check-in|paid (?:plan|licen[cs]e|subscription)|per deployment|Stripe/i;
  for (const [file, text] of copy) {
    const said = text.split('\n').filter((line) => sold.test(line) && !/\bno (?:licence key, no )?trial\b|no key|No key|no Pro key/i.test(line));
    assert.deepEqual(said, [], file);
  }
});

test('the price catalog, the ROI calculator and the refund policy are gone', () => {
  for (const path of ['../src/data/catalog.generated.mjs', '../src/lib/pricing-facts.mjs', '../src/lib/roi.mjs', '../src/components/RoiCalculator.astro', '../src/legal/refund-policy.md', '../../catalog/pricing.json']) {
    assert.ok(!existsSync(new URL(path, import.meta.url)), path);
  }
});

test('the comparison has no footnote behind a key, a tier or a licence', () => {
  const comparison = read('../src/data/comparison.ts');
  assert.doesNotMatch(comparison, /note: \d/);
  assert.match(comparison, /feature: 'Licence', oss: 'MIT, free', pro: 'MIT, free', console: 'MIT, free'/);
});

test('the pricing page links the security and reliability brief, and the page exists', () => {
  assert.match(pricing, /href: '\/docs\/evaluate\/security-and-reliability\.html'/);
  readFileSync(new URL('../../docs/site/evaluate/security-and-reliability.md', import.meta.url), 'utf8');
});
