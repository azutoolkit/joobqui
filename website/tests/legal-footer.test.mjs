// The footers link every legal page: a policy that exists and is not linked fails here (#119).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';

const legal = new URL('../src/legal/', import.meta.url);
const docs = JSON.parse(readFileSync(new URL('docs.json', legal), 'utf8'));
// Every published legal page is a policy and is in the footer.
const NOT_IN_FOOTER = [];
const CUT = { license: '/terms', cookies: '/privacy#cookies', dmca: '/acceptable-use', 'order-form': '/terms' };
// The Refund Policy went when the software became free (MIT). Its address redirects to the Terms; the legal texts still
// link it until the owner has revised them (they are not edited without review), so the "no page links" check skips it.
const CUT_STILL_LINKED = { refund: '/terms' };

test('every legal document on disk is in the registry', () => {
  const files = readdirSync(legal).filter((f) => f.endsWith('.md')).map((f) => f.replace(/\.md$/, '')).sort();
  assert.deepEqual(docs.map((d) => d.file).sort(), files);
});

test('the footer links every legal page', () => {
  const unlinked = docs.filter((d) => !d.footer).map((d) => d.slug);
  assert.deepEqual(unlinked, NOT_IN_FOOTER);
});

test('the website footer takes its legal links from the registry, and the docs footer too', () => {
  const site = readFileSync(new URL('../src/data/site.config.ts', import.meta.url), 'utf8');
  assert.match(site, /legalDocs\.filter\(\(doc\) => doc\.footer\)/);
  const docsSite = readFileSync(new URL('../../docs/site/.vitepress/config.mts', import.meta.url), 'utf8');
  assert.match(docsSite, /website\/src\/legal\/docs\.json/);
});

test('the pages that were cut are redirects, and no page links to them', () => {
  const config = readFileSync(new URL('../astro.config.mjs', import.meta.url), 'utf8');
  for (const [slug, to] of Object.entries({ ...CUT, ...CUT_STILL_LINKED })) {
    assert.ok(!docs.some((d) => d.slug === slug), `/${slug} is still in docs.json`);
    assert.ok(config.includes(`'/${slug}': '${to}'`), `astro.config.mjs does not redirect /${slug} to ${to}`);
  }
  const link = new RegExp(`\\]\\(/(${Object.keys(CUT).join('|')})[)#]`);
  for (const d of docs) {
    const text = readFileSync(new URL(`${d.file}.md`, legal), 'utf8');
    assert.ok(!link.test(text), `${d.file}.md links to a page that was cut`);
    assert.ok(!/License Agreement|Cookie Policy|DMCA Policy/.test(text), `${d.file}.md names a document that was cut`);
  }
});

test('the footer shows the security page and a support address', () => {
  const site = readFileSync(new URL('../src/data/site.config.ts', import.meta.url), 'utf8');
  assert.match(site, /label: 'Security', href: '\/docs\/evaluate\/security-and-reliability\.html'/);
  assert.match(site, /mailto:\$\{legalConfig\.supportEmail\}/);
});
