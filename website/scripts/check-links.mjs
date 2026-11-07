// Checks the links of the built site (dist/, after `pnpm build`), the docs site in dist/docs included: every root-relative
// link must reach a built page or file, and every #anchor an id on its page. Every redirect stub (a page with
// <meta http-equiv="refresh">, written by scripts/build-docs.mjs) must point at a page that is not itself a stub, and every
// old URL in scripts/docs-redirects.json must be served. External links are not fetched. `pnpm check:links`; exits 1 on
// a bad link. With BASE_PATH set, the base is taken off a link before it is looked up.
import { existsSync, readdirSync, readFileSync, statSync } from 'node:fs';
import { dirname, join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';

const dist = join(dirname(fileURLToPath(import.meta.url)), '..', 'dist');
const base = (process.env.BASE_PATH ?? '/').replace(/\/?$/, '/');
if (!existsSync(dist)) {
  console.error('check-links: no dist/; run `pnpm build` first');
  process.exit(1);
}

const pages = new Map();
const walk = (dir) => {
  for (const name of readdirSync(dir)) {
    const path = join(dir, name);
    if (statSync(path).isDirectory()) walk(path);
    else if (name.endsWith('.html')) pages.set(path, readFileSync(path, 'utf8'));
  }
};
walk(dist);

const ids = new Map();
const idsOf = (file) => {
  if (!ids.has(file)) ids.set(file, new Set([...pages.get(file).matchAll(/\sid="([^"]+)"/g)].map((m) => m[1])));
  return ids.get(file);
};
const decode = (text) => text.replace(/&amp;/g, '&').replace(/&#x27;|&#39;/g, "'").replace(/&quot;/g, '"');
const resolve = (path) => {
  const local = decodeURIComponent(path.startsWith(base) ? path.slice(base.length) : path.slice(1));
  for (const candidate of [join(dist, local), join(dist, local, 'index.html')]) {
    if (existsSync(candidate) && statSync(candidate).isFile()) return candidate;
  }
  return null;
};

const bad = [];
let checked = 0;
const isStub = (file) => pages.get(file)?.includes('http-equiv="refresh"');
let stubs = 0;
for (const [file, text] of pages) {
  const m = /http-equiv="refresh" content="0; url=([^"]+)"/.exec(text);
  if (!m) continue;
  stubs++;
  const href = decode(m[1]);
  const target = href.startsWith('/') ? resolve(href.split('#')[0]) : null;
  if (!target) bad.push(`${relative(dist, file)}: redirects to ${href} (no such page)`);
  else if (isStub(target)) bad.push(`${relative(dist, file)}: redirects to ${href}, itself a redirect`);
}
const redirectsFile = join(dirname(fileURLToPath(import.meta.url)), 'docs-redirects.json');
const oldUrls = Object.keys(JSON.parse(readFileSync(redirectsFile, 'utf8')));
for (const old of oldUrls) if (!resolve(`${base}${old.slice(1)}`)) bad.push(`docs-redirects.json: ${old} is not served`);
for (const [file, text] of pages) {
  for (const [, raw] of text.matchAll(/\shref="([^"]+)"/g)) {
    const href = decode(raw);
    if (/^(https?:|mailto:|data:|javascript:)/.test(href)) continue;
    checked++;
    const where = relative(dist, file);
    if (href.startsWith('#')) {
      if (href.length > 1 && !idsOf(file).has(decodeURIComponent(href.slice(1)))) bad.push(`${where}: ${href} (no such anchor)`);
      continue;
    }
    // A relative link (the docs site writes ./page.html) is resolved against the page's own URL.
    const absolute = href.startsWith('/') ? href : new URL(href, `http://site${base}${where.split('\\').join('/')}`).pathname + (href.includes('#') ? `#${href.split('#')[1]}` : '');
    const [path, anchor] = absolute.split('#');
    const target = resolve(path);
    if (!target) bad.push(`${where}: ${href} (no such page)`);
    else if (anchor && pages.has(target) && !pages.get(target).includes('http-equiv="refresh"') && !idsOf(target).has(decodeURIComponent(anchor))) {
      bad.push(`${where}: ${href} (no such anchor)`);
    }
  }
}
for (const line of bad) console.error(line);
console.log(`check-links: ${pages.size} pages (${stubs} redirect stubs), ${checked} links, ${oldUrls.length} old URLs, ${bad.length} bad`);
process.exit(bad.length ? 1 : 0);
