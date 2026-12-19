// Checks the pricing cards of the built site's /pricing page (dist/, after `astro build`) in a real browser at 360, 768, 1024 and 1440 px
// (the site has one theme): no horizontal scroll, no card whose content overflows it, no empty column, no card alone
// on a row, every card on one row from desktop width; and under them exactly one support card, whose only link is the
// contact address, with no amount on it. `pnpm check:pricing`; exits 1 on a failure. Needs Playwright (not a
// dependency of the site): without it the check is skipped, unless REQUIRE_PLAYWRIGHT=1. PRICING_DIST points at another
// build, which must be built for the domain root (no BASE_PATH).
import { createServer } from 'node:http';
import { createRequire } from 'node:module';
import { existsSync, readFileSync, statSync } from 'node:fs';
import { dirname, extname, join, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';

const dist = resolve(process.env.PRICING_DIST ?? join(dirname(fileURLToPath(import.meta.url)), '..', 'dist'));
const TYPES = { '.html': 'text/html', '.css': 'text/css', '.js': 'text/javascript', '.mjs': 'text/javascript', '.json': 'application/json', '.svg': 'image/svg+xml', '.woff2': 'font/woff2', '.png': 'image/png', '.ico': 'image/x-icon' };
// One card per entry of `pricing` in src/data/pricing.ts (tests/pricing-copy.test.mjs names them): all free.
const source = readFileSync(join(dirname(fileURLToPath(import.meta.url)), '..', 'src', 'data', 'pricing.ts'), 'utf8');
const CARDS = (source.slice(source.indexOf('export const pricing:'), source.indexOf('export const support')).match(/^\s+id: '/gm) ?? []).length;

let chromium;
try {
  ({ chromium } = createRequire(import.meta.url)('playwright'));
} catch {
  console.log('check-pricing-layout: Playwright is not installed, skipped');
  process.exit(process.env.REQUIRE_PLAYWRIGHT === '1' ? 1 : 0);
}
if (!existsSync(join(dist, 'index.html'))) {
  console.error('check-pricing-layout: no dist/index.html; run `astro build` first');
  process.exit(1);
}

function fileFor(url) {
  const path = decodeURIComponent(new URL(url, 'http://localhost').pathname);
  const file = resolve(join(dist, path));
  if (file !== dist && !file.startsWith(dist + sep)) return null;
  const target = existsSync(file) && statSync(file).isDirectory() ? join(file, 'index.html') : file;
  return existsSync(target) && statSync(target).isFile() ? target : null;
}

const server = createServer((request, response) => {
  try {
    const file = fileFor(request.url);
    if (!file) return response.writeHead(404).end();
    response.writeHead(200, { 'content-type': TYPES[extname(file)] ?? 'application/octet-stream' }).end(readFileSync(file));
  } catch {
    response.writeHead(400).end();
  }
});
await new Promise((resolveListening) => server.listen(0, '127.0.0.1', resolveListening));

const measure = () => {
  const cards = [...document.querySelectorAll('#pricing .tier')];
  if (cards.length === 0) return { count: 0 };
  const rows = new Map();
  for (const card of cards) rows.set(card.offsetTop, (rows.get(card.offsetTop) ?? 0) + 1);
  const support = [...document.querySelectorAll('#pricing [data-support]')];
  const supportLinks = support.flatMap((card) => [...card.querySelectorAll('a')].map((a) => a.getAttribute('href')));
  return {
    support: support.length,
    supportLinks,
    supportAmount: support.some((card) => /[$€£]\s?\d/.test(card.textContent)),
    supportOverflowing: support.filter((card) => card.scrollWidth > card.clientWidth + 1).length,
    portalLinks: [...document.querySelectorAll('a[href*="app.joobq.io"]')].length,
    count: cards.length,
    columns: new Set(cards.map((card) => card.offsetLeft)).size,
    perRow: [...rows.values()],
    overflowing: cards.filter((card) => card.scrollWidth > card.clientWidth + 1).length,
    scrollX: document.documentElement.scrollWidth - window.innerWidth,
    // Space left at the right of the grid after its widest row: more than a gutter means an empty column.
    emptyRight: Math.round(cards[0].parentElement.getBoundingClientRect().right - Math.max(...cards.map((card) => card.getBoundingClientRect().right))),
  };
};

const failures = [];
let browser;
try {
  browser = await chromium.launch();
  for (const width of [360, 768, 1024, 1440]) {
    const page = await browser.newPage({ viewport: { width, height: 900 } });
    try {
      await page.goto(`http://127.0.0.1:${server.address().port}/pricing`);
      await page.evaluate(() => document.fonts.ready);
      const m = await page.evaluate(measure);
      const at = `${width}px`;
      if (m.count !== CARDS) {
        failures.push(`${at}: found ${m.count} pricing cards, expected ${CARDS} (the entries of pricing.ts)`);
        continue;
      }
      if (m.support !== 1) failures.push(`${at}: found ${m.support} support cards, expected 1`);
      if (m.supportLinks.length !== 1 || !/^mailto:[^@]+@joobq\.io$/.test(m.supportLinks[0] ?? '')) failures.push(`${at}: the support card's links are [${m.supportLinks.join(', ')}], expected one mailto: contact link`);
      if (m.supportAmount) failures.push(`${at}: the support card shows an amount of money`);
      if (m.supportOverflowing > 0) failures.push(`${at}: the support card's content is wider than the card`);
      if (m.portalLinks > 0) failures.push(`${at}: ${m.portalLinks} link(s) to the licence portal`);
      if (m.scrollX > 0) failures.push(`${at}: the page scrolls sideways by ${m.scrollX}px`);
      if (m.overflowing > 0) failures.push(`${at}: ${m.overflowing} card(s) have content wider than the card`);
      if (m.columns > m.count || m.emptyRight > 24) failures.push(`${at}: an empty column (${m.columns} columns for ${m.count} cards, ${m.emptyRight}px unused at the right)`);
      if (m.perRow.some((n) => n !== m.columns)) failures.push(`${at}: rows of ${m.perRow.join(', ')} cards in ${m.columns} columns (a card alone or a short row)`);
      if (width >= 1024 && m.perRow.length !== 1) failures.push(`${at}: the ${m.count} cards do not share one row`);
    } finally {
      await page.close();
    }
  }
} catch (error) {
  failures.push(`the browser run failed: ${error.message}`);
} finally {
  await browser?.close();
  server.close();
}

failures.forEach((failure) => console.error(`check-pricing-layout: ${failure}`));
if (failures.length === 0) console.log('check-pricing-layout: 4 viewports ok (360, 768, 1024, 1440 px)');
process.exit(failures.length === 0 ? 0 : 1);
