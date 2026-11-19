// The company's legal name has one home, src/legal/legal-config.mjs: the legal pages, both footers and the pages'
// Organization metadata read it from there, and nothing types it.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { legalConfig } from '../src/legal/legal-config.mjs';

const root = fileURLToPath(new URL('../..', import.meta.url));
const read = (path) => readFileSync(join(root, path), 'utf8');
const SKIP = new Set(['node_modules', 'dist', 'cache', '.astro']);
const files = (dir) =>
  readdirSync(join(root, dir)).flatMap((name) => {
    if (SKIP.has(name)) return [];
    const path = join(dir, name);
    return statSync(join(root, path)).isDirectory() ? files(path) : [path];
  });

test('the legal name is JoobQ LLC', () => {
  assert.equal(legalConfig.companyName, 'JoobQ LLC');
});

test('no page types the company name: it comes from the setting', () => {
  const typed = [...files('website/src'), ...files('docs/site')]
    .filter((path) => /\.(md|astro|ts|mts|mjs|vue|json)$/.test(path) && path !== 'website/src/legal/legal-config.mjs')
    .filter((path) => /JoobQ,? (LLC|L\.L\.C\.)/.test(read(path)));
  assert.deepEqual(typed, []);
});

test('the website footer, the docs footer and the metadata read the setting', () => {
  assert.match(read('website/src/data/site.config.ts'), /copyrightLine: `© \$\{new Date\(\)\.getFullYear\(\)\} \$\{legalConfig\.companyName\}`/);
  assert.match(read('website/src/components/Footer.astro'), /\{site\.copyrightLine\}/);
  assert.match(read('website/src/layouts/BaseLayout.astro'), /legalName: site\.legalName/);
  assert.match(read('docs/site/.vitepress/config.mts'), /legalConfig\.companyName/);
});

test('every legal document names the company through the token', () => {
  const docs = JSON.parse(read('website/src/legal/docs.json'));
  const without = docs.map((d) => d.file).filter((file) => !read(`website/src/legal/${file}.md`).includes('{{companyName}}'));
  assert.deepEqual(without, []);
});

test('the mailing address is typed once, in the setting', () => {
  assert.equal(legalConfig.mailingAddress, '111 Town Square Pl Ste 1238 PMB 739610, Jersey City, New Jersey 07310-1810, United States');
  const typed = [...files('website/src'), ...files('docs/site')]
    .filter((path) => /\.(md|astro|ts|mts|mjs|vue|json)$/.test(path) && path !== 'website/src/legal/legal-config.mjs')
    .filter((path) => /Town Square|07310/.test(read(path)));
  assert.deepEqual(typed, []);
  assert.match(read('website/src/layouts/BaseLayout.astro'), /streetAddress: legalConfig\.postalAddress\.street/);
});
