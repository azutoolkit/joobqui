import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import catalog from '../src/data/catalog.generated.mjs';

// Source scans: the cards are data in pricing.ts and comparison.ts, so these pin the claims they must (not) make.
const read = (path) => readFileSync(new URL(path, import.meta.url), 'utf8');
const pricing = read('../src/data/pricing.ts');
const enterprise = pricing.slice(pricing.indexOf("id: 'enterprise'"));

test('the Enterprise blurb says what Enterprise adds (deployments, single sign-on), not seats Pro already has', () => {
  const blurb = enterprise.match(/blurb: (.*),\n/)?.[1] ?? '';
  assert.match(blurb, /facts\.enterprise\.deploymentsLabel/);
  assert.match(blurb, /single sign-on/i);
  assert.doesNotMatch(blurb, /unlimited accounts/i);
});

test('no Enterprise bullet lists seats as an addition to Pro, and the terms do not send Enterprise through checkout', () => {
  assert.doesNotMatch(enterprise.slice(0, enterprise.indexOf('cta:')), /unlimited accounts/i);
  assert.match(pricing, /Enterprise yearly by contract/);
});

test('Enterprise is contact-only exactly when the catalog says it is not self-serve', () => {
  const contact = /cta: \{ label: 'Contact sales', href: 'contact' \}/.test(enterprise);
  assert.equal(contact, catalog.tiers.enterprise.self_serve === false);
});

test('the comparison does not call the tiers flat monthly', () => {
  assert.doesNotMatch(read('../src/data/comparison.ts'), /flat monthly/i);
});

test('each paid card says what support it includes', () => {
  assert.doesNotMatch(pricing, /TODO\(#61\)/);
  const pro = pricing.slice(pricing.indexOf("id: 'pro'"), pricing.indexOf("id: 'enterprise'"));
  assert.match(pro, /'Email support'/);
  assert.match(pro, /'Unlimited workers'/);
  for (const line of ['Priority live support', 'Multi-year licences', 'Payment by invoice or purchase order', 'procurement process']) {
    assert.ok(enterprise.includes(line), line);
  }
});

test('the pricing page links the security and reliability brief, and the page exists', () => {
  const data = readFileSync(new URL('../src/data/pricing.ts', import.meta.url), 'utf8');
  assert.match(data, /href: '\/docs\/evaluate\/security-and-reliability\.html'/);
  readFileSync(new URL('../../docs/site/evaluate/security-and-reliability.md', import.meta.url), 'utf8');
});
