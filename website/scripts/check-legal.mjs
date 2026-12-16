// Checks the legal pages of the built site (dist/, after `astro build`): the five documents exist and carry their
// title, canonical URL, table of contents, last-updated badge and cross-navigation; no {{token}} is left unreplaced;
// while legalConfig.reviewed is false every page shows the draft banner, and every [PLACEHOLDER], [OWNER: ...] and [COUNSEL: ...] blank is listed; sitemap.xml
// names the pages and robots.txt points at it; the footer links to the five public policies. `pnpm check:legal`;
// exits 1 on a failure. LEGAL_ALLOW_PARTIAL=1 allows documents that are not written yet (they are reported).
import { existsSync, readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const dist = join(root, 'dist');
const REQUIRED = ['terms', 'privacy', 'dpa', 'subprocessors', 'acceptable-use'];
// Pages that were cut or merged (2026-11-19): each old address must be a redirect stub to the page that took its place.
const REDIRECTS = { license: '/terms', cookies: '/privacy#cookies', dmca: '/acceptable-use', 'order-form': '/terms', refund: '/terms' };
// The footer links every policy that docs.json marks `footer: true`.
const FOOTER_LINKS = JSON.parse(readFileSync(join(root, 'src', 'legal', 'docs.json'), 'utf8')).filter((doc) => doc.footer).map((doc) => doc.slug);
const partial = process.env.LEGAL_ALLOW_PARTIAL === '1';

const failures = [];
const fail = (message) => failures.push(message);
const read = (...parts) => {
  const file = join(dist, ...parts);
  return existsSync(file) ? readFileSync(file, 'utf8') : null;
};

if (!existsSync(dist)) {
  console.error('check-legal: no dist/; run `pnpm build` (or `astro build`) first');
  process.exit(1);
}

const config = (await import(join(root, 'src', 'legal', 'legal-config.mjs'))).legalConfig;
// The address the build used for canonical URLs (astro.config.mjs: SITE_URL, else the config's).
const siteUrl = (process.env.SITE_URL ?? config.websiteUrl).replace(/\/$/, '');
const base = (process.env.BASE_PATH ?? '/').replace(/\/?$/, '');
const origin = siteUrl + base;
const registry = JSON.parse(readFileSync(join(root, 'src', 'legal', 'docs.json'), 'utf8'));
const written = new Set(registry.map((doc) => doc.slug));
const placeholders = new Map();

for (const slug of REQUIRED) {
  if (!written.has(slug)) {
    if (!partial) fail(`/${slug}: the document is not in src/legal/docs.json`);
    continue;
  }
  const entry = registry.find((doc) => doc.slug === slug);
  const html = read(slug, 'index.html');
  if (!html) {
    fail(`/${slug}: no built page (dist/${slug}/index.html)`);
    continue;
  }
  if (!/<h1[^>]*>[\s\S]*?<\/h1>/.test(html)) fail(`/${slug}: no <h1>`);
  if (!html.includes(`<title>${entry.title}`)) fail(`/${slug}: <title> does not start with "${entry.title}"`);
  if (!html.includes(`<link rel="canonical" href="${origin}/${slug}"`)) fail(`/${slug}: canonical URL is not ${origin}/${slug}`);
  if (!/<meta name="description" content="[^"]{20,}"/.test(html)) fail(`/${slug}: no meta description`);
  if (registry.length > 1 && !html.includes('aria-label="Legal documents"')) fail(`/${slug}: no cross-navigation between the legal documents`);
  if (!html.includes('aria-label="Table of contents"')) fail(`/${slug}: no table of contents`);
  if (!html.includes(`Last updated: ${config.lastUpdated}`)) fail(`/${slug}: no "Last updated: ${config.lastUpdated}" badge`);
  if (/\{\{[^}]*\}\}/.test(html)) fail(`/${slug}: an unreplaced {{token}} is left`);
  const banner = html.includes('data-legal-draft');
  if (!config.reviewed && !banner) fail(`/${slug}: legalConfig.reviewed is false but the draft banner is missing`);
  const noindex = html.includes('<meta name="robots" content="noindex"');
  if (!config.reviewed && !noindex) fail(`/${slug}: a draft must carry <meta name="robots" content="noindex">`);
  if (config.reviewed && noindex) fail(`/${slug}: reviewed, but the page is still noindex`);
  if (config.reviewed && banner) fail(`/${slug}: legalConfig.reviewed is true but the draft banner is still shown`);
  // Blanks: [PLACEHOLDER: ...], and the [OWNER: ...] / [COUNSEL: ...] questions the drafts put to the owner and counsel.
  const found = html.match(/\[[^\]\n]*(?:PLACEHOLDER|OWNER:|COUNSEL:)[^\]\n]*\]/g) ?? [];
  placeholders.set(slug, new Set(found));
  if (config.reviewed && found.length) fail(`/${slug}: reviewed, but ${found.length} [PLACEHOLDER] field(s) remain`);
}

for (const [slug, to] of Object.entries(REDIRECTS)) {
  const html = read(slug, 'index.html');
  if (written.has(slug)) fail(`/${slug}: cut, but still in src/legal/docs.json`);
  else if (!html) fail(`/${slug}: no redirect stub (astro.config.mjs redirects)`);
  else if (!new RegExp(`http-equiv="refresh" content="[^"]*url=${(base + to).replace(/[#/]/g, '\\$&')}"`, 'i').test(html)) fail(`/${slug}: does not redirect to ${to}`);
}
if (!read('privacy', 'index.html')?.includes('id="cookies"')) fail('/privacy: no #cookies anchor for the /cookies redirect');

const sitemap = read('sitemap.xml');
if (!sitemap) fail('sitemap.xml is missing');
else if (config.reviewed) {
  for (const slug of written) if (!sitemap.includes(`<loc>${origin}/${slug}</loc>`)) fail(`sitemap.xml does not list /${slug}`);
} else {
  for (const slug of written) if (sitemap.includes(`<loc>${origin}/${slug}</loc>`)) fail(`sitemap.xml lists the draft (noindex) page /${slug}`);
}
const robots = read('robots.txt');
if (!robots) fail('robots.txt is missing');
else if (!robots.includes(`Sitemap: ${origin}/sitemap.xml`)) fail('robots.txt does not point at the sitemap');

const home = read('index.html');
if (!home) fail('the home page is not built');
else for (const slug of FOOTER_LINKS) if (written.has(slug) && !new RegExp(`<footer[\\s\\S]*href="${base}/${slug}"[\\s\\S]*</footer>`).test(home)) fail(`the footer does not link to /${slug}`);

const missing = REQUIRED.filter((slug) => !written.has(slug));
if (missing.length) console.log(`check-legal: not written yet: ${missing.map((s) => '/' + s).join(', ')}`);
const all = new Set([...placeholders.values()].flatMap((set) => [...set]));
if (all.size) console.log(`check-legal: ${all.size} distinct [PLACEHOLDER] field(s) to finalize with counsel:\n  ${[...all].sort().join('\n  ')}`);

if (failures.length) {
  console.error(`check-legal: ${failures.length} problem(s):\n  ${failures.join('\n  ')}`);
  process.exit(1);
}
console.log(`check-legal: ${written.size} legal page(s) ok${config.reviewed ? '' : ' (draft: legalConfig.reviewed is false)'}`);
