import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { test } from 'node:test';

// Source scans: the cards are data in pricing.ts and comparison.ts, so these pin the claims they must (not) make.
// JoobQ, JoobQ Pro and JoobQUI are free: there is no plan, no trial, no licence portal and nothing to buy. One card
// offers paid support, by contact.
const read = (path) => readFileSync(new URL(path, import.meta.url), 'utf8');
// What a visitor reads: the file without its comments (a comment may name what the copy must not say).
const copy = (path) => read(path).replace(/\/\*[\s\S]*?\*\//g, '').replace(/^\s*\/\/.*$/gm, '').replace(/\{\/\*[\s\S]*?\*\/\}/g, '');
const pricing = copy('../src/data/pricing.ts');
const section = (source, start, end) => source.slice(source.indexOf(start), end ? source.indexOf(end) : undefined);
const cards = section(pricing, 'export const pricing:', 'const contactAddress');
const support = section(pricing, 'export const support', 'export const sovereignty');

// Every file of src/ that holds site copy or lays it out. The legal texts and their config are counsel's (src/legal);
// the generated catalog copy and its formatter (lib/pricing-facts.mjs) are the frozen price list those texts print.
const FROZEN = /\.generated\.|^pricing-facts\.mjs$/;
const siteFiles = (dir = '../src/') =>
  readdirSync(new URL(dir, import.meta.url), { withFileTypes: true }).flatMap((entry) => {
    const path = `${dir}${entry.name}`;
    if (entry.isDirectory()) return path === '../src/legal' ? [] : siteFiles(`${path}/`);
    return /\.(ts|mjs|astro|css)$/.test(entry.name) && !FROZEN.test(entry.name) ? [path] : [];
  });

test('the pricing page has two cards, both free, and neither is a paid plan', () => {
  assert.deepEqual([...cards.matchAll(/^\s+id: '([\w-]+)'/gm)].map((m) => m[1]), ['queue', 'joobqui']);
  assert.deepEqual([...cards.matchAll(/^\s+price: '([^']*)'/gm)].map((m) => m[1]), ['Free', 'Free']);
  assert.doesNotMatch(cards, /period:|scope:/);
  assert.doesNotMatch(pricing, /id: '(pro|enterprise|free)'/);
});

test('the JoobQUI card says what every server includes: single sign-on, audit streaming, no counted accounts or deployments', () => {
  const joobqui = section(cards, "id: 'joobqui'");
  assert.match(joobqui, /single sign-on/i);
  assert.match(joobqui, /Audit log streaming/);
  assert.match(joobqui, /\{ label: 'Accounts', value: 'Unlimited' \}/);
  assert.match(joobqui, /\{ label: 'Deployments', value: 'Unlimited' \}/);
  assert.match(joobqui, /\{ label: 'Licence', value: 'MIT' \}/);
  assert.match(joobqui, /no call to JoobQ/);
});

test('JoobQUI is MIT licensed, as the cards say', () => {
  assert.match(read('../../LICENSE'), /^MIT License/);
  assert.match(read('../../shard.yml'), /^license: MIT$/m);
});

test('there is exactly one support card: by contact, with no amount, no period and no other link', () => {
  assert.equal(pricing.match(/href: 'contact'/g)?.length, 1);
  assert.match(support, /cta: \{ label: '[^']+', href: 'contact' \}/);
  assert.equal(support.match(/href:/g).length, 1);
  assert.doesNotMatch(support, /price|period|\$\d|per (month|year|seat|deployment)/i);
  // Nothing in the repository backs a response time or a service level, so the card promises none.
  assert.doesNotMatch(support, /\bSLA\b|within \d|business (day|hour)|24\s?[/x]\s?7|priority|guarantee/i);
});

test('the contact link is the address the site configuration already holds, a mailto', () => {
  const config = copy('../src/data/site.config.ts');
  const contact = config.match(/contactUrl: '([^']+)'/)?.[1];
  assert.match(contact ?? '', /^mailto:[\w.+-]+@joobq\.io$/);
  // The component, not the data, turns 'contact' into that address, for the cards and the support card alike.
  assert.match(read('../src/components/PricingCards.astro'), /href === 'contact' \? site\.contactUrl : url\(href\)/);
  assert.match(read('../src/components/PricingCards.astro'), /ctaHref\(support\.cta\.href\)/);
});

test('no page offers a trial, a paid plan or a checkout', () => {
  for (const path of siteFiles()) {
    const text = copy(path);
    assert.doesNotMatch(text, /\btrial\b/i, `${path} mentions a trial`);
    assert.doesNotMatch(text, /\b(Buy|subscription|Stripe)\b/, `${path} sells something`);
    assert.doesNotMatch(text, /per deployment|flat (price|fee)|\/ (month|year)\b|Enterprise (plan|tier)|paid plan|\bseats?\b/i, `${path} describes a paid plan`);
    assert.doesNotMatch(text, /commercial software|proprietary/i, `${path} calls the software commercial`);
  }
});

test('nothing that states what the software costs has a checkout', () => {
  // The home page's saga example is a shop's checkout and the console replica has a `checkout-api` service, so the
  // word is refused where the site talks about its own price, not everywhere.
  for (const path of ['data/pricing.ts', 'data/faq.ts', 'data/pages.ts', 'data/enterprise-ready.ts', 'data/site.config.ts', 'components/PricingCards.astro', 'components/home/HomePricing.astro', 'pages/pricing.astro', 'pages/enterprise-ready.astro']) {
    assert.doesNotMatch(copy(`../src/${path}`), /checkout/i, `${path} has a checkout`);
  }
});

test('no page links the licence portal or describes a licence check', () => {
  for (const path of siteFiles()) {
    const text = copy(path);
    assert.doesNotMatch(text, /app\.joobq\.io|controlPlane|signUpUrl|trialUrl|Licence portal/, `${path} links the portal`);
    assert.doesNotMatch(text, /\bcheck-?ins?\b|\bgrace\b|\b402\b|paid_license_required|\blapse[sd]?\b|license service|Sign in with JoobQ/i, `${path} describes a licence check`);
  }
});

test('the cost calculator is gone', () => {
  for (const path of siteFiles()) assert.doesNotMatch(read(path), /RoiCalculator|lib\/roi/, path);
});

test('the comparison states the licence of each part and no tier', () => {
  const comparison = copy('../src/data/comparison.ts');
  assert.doesNotMatch(comparison, /flat monthly/i);
  assert.doesNotMatch(comparison, /\btiers?\b|licensed'/i);
  assert.match(comparison, /feature: 'Licensing', oss: 'MIT, free', pro: 'MIT, free', console: 'MIT, free, no licence key'/);
});

test('the pricing page links the security and reliability brief, and the page exists', () => {
  assert.match(pricing, /href: '\/docs\/evaluate\/security-and-reliability\.html'/);
  readFileSync(new URL('../../docs/site/evaluate/security-and-reliability.md', import.meta.url), 'utf8');
});

test('the hero and the closing band lead to steps that exist: the quickstart and the SDK install guide', () => {
  const config = copy('../src/data/site.config.ts');
  const home = copy('../src/data/home.ts');
  assert.match(config, /primary: \{ label: '[^']+', href: '\/docs\/quickstart\.html' \}/);
  assert.match(home, /primary: \{ label: '[^']+', href: '\/docs\/quickstart\.html' \}/);
  assert.match(home, /secondary: \{ label: '[^']+', href: '\/docs\/develop\/' \}/);
  for (const page of ['quickstart.md', 'develop/index.md']) readFileSync(new URL(`../../docs/site/${page}`, import.meta.url), 'utf8');
});
