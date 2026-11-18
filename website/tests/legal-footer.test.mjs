// The footers link every legal page: a policy that exists and is not linked fails here (#119).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';

const legal = new URL('../src/legal/', import.meta.url);
const docs = JSON.parse(readFileSync(new URL('docs.json', legal), 'utf8'));
// Not a policy: the template of the form an Enterprise customer signs, linked from the Terms and the pricing page.
const NOT_IN_FOOTER = ['order-form'];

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
