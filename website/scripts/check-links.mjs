// Checks the links of the built site (dist/, after `pnpm build`): every root-relative link must reach a built page or
// file, and every #anchor an id on its page. External links are not fetched. `pnpm check:links`; exits 1 on a bad link.
// With BASE_PATH set, the base is taken off a link before it is looked up.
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
    if (!href.startsWith('/')) {
      bad.push(`${where}: ${href} (relative link)`);
      continue;
    }
    const [path, anchor] = href.split('#');
    const target = resolve(path);
    if (!target) bad.push(`${where}: ${href} (no such page)`);
    else if (anchor && pages.has(target) && !pages.get(target).includes('http-equiv="refresh"') && !idsOf(target).has(decodeURIComponent(anchor))) {
      bad.push(`${where}: ${href} (no such anchor)`);
    }
  }
}
for (const line of bad) console.error(line);
console.log(`check-links: ${pages.size} pages, ${checked} links, ${bad.length} bad`);
process.exit(bad.length ? 1 : 0);
