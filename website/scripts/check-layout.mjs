// Checks every page of the built site (dist/, after `pnpm build`, which adds the docs under dist/docs) in a real browser
// at 360, 768, 1024 and 1280 px: the page never scrolls sideways, and no link, button or field ends past the right edge
// unless it sits in a container that scrolls (a wide table, a code block). The second rule is what catches a fixed nav
// bar whose last links are cut off: a fixed bar does not make the page scroll. At the widest width it also measures the
// corners: nothing drawn is rounder than a panel's 8px, which is how a default of the docs theme (a pill button) shows.
// `pnpm check:layout`; exits 1 on a failure. Needs Playwright (not a dependency of the site): without it the check is
// skipped, unless REQUIRE_PLAYWRIGHT=1. LAYOUT_DIST points at another build, built for the domain root (no BASE_PATH).
import { createServer } from 'node:http';
import { createRequire } from 'node:module';
import { existsSync, readFileSync, readdirSync, statSync } from 'node:fs';
import { dirname, extname, join, relative, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';

const dist = resolve(process.env.LAYOUT_DIST ?? join(dirname(fileURLToPath(import.meta.url)), '..', 'dist'));
const TYPES = { '.html': 'text/html', '.css': 'text/css', '.js': 'text/javascript', '.mjs': 'text/javascript', '.json': 'application/json', '.svg': 'image/svg+xml', '.woff2': 'font/woff2', '.png': 'image/png', '.webp': 'image/webp', '.ico': 'image/x-icon' };
const WIDTHS = [360, 768, 1024, 1280];
// The docs are some eighty pages of one layout: these have each of its shapes (home, a guide, wide tables, code groups,
// a diagram). Every page of the site itself is checked.
const DOCS = ['/docs/', '/docs/quickstart.html', '/docs/reference/configuration.html', '/docs/operate/scale/benchmarks.html', '/docs/develop/workflows/sagas.html', '/docs/evaluate/architecture.html'];

let chromium;
try {
  ({ chromium } = createRequire(import.meta.url)('playwright'));
} catch {
  console.log('check-layout: Playwright is not installed, skipped');
  process.exit(process.env.REQUIRE_PLAYWRIGHT === '1' ? 1 : 0);
}
if (!existsSync(join(dist, 'index.html'))) {
  console.error('check-layout: no dist/index.html; run `pnpm build` first');
  process.exit(1);
}

/** The site's own pages: every index.html outside dist/docs, as a path. */
function sitePages(directory = dist) {
  return readdirSync(directory, { withFileTypes: true }).flatMap((entry) => {
    const full = join(directory, entry.name);
    if (entry.isDirectory()) return full === join(dist, 'docs') || entry.name.startsWith('_') ? [] : sitePages(full);
    return entry.name === 'index.html' ? [`/${relative(dist, directory).split(sep).join('/')}${directory === dist ? '' : '/'}`] : [];
  });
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
  const width = document.documentElement.clientWidth;
  /** Inside something that scrolls sideways, or that clips on purpose (a carousel of tabs, a truncated cell). */
  const contained = (element) => {
    for (let parent = element.parentElement; parent && parent !== document.body; parent = parent.parentElement) {
      if (/(auto|scroll|hidden|clip)/.test(getComputedStyle(parent).overflowX)) return true;
    }
    return false;
  };
  const cut = [];
  for (const element of document.querySelectorAll('a[href], button, input, select, textarea, summary')) {
    const box = element.getBoundingClientRect();
    const style = getComputedStyle(element);
    if (box.width === 0 || box.height === 0 || style.visibility === 'hidden' || style.display === 'none') continue;
    if (box.right > width + 1 && box.left < width && !contained(element)) {
      cut.push(`${element.tagName.toLowerCase()} "${(element.innerText || element.getAttribute('aria-label') || '').trim().replace(/\s+/g, ' ').slice(0, 30)}" ends at ${Math.round(box.right)}`);
    }
  }
  // Corners rounder than a panel's 8px. A circle (a switch's knob, a radio) is round by nature, and the docs' theme
  // switch is a track: everything else is a control (6px) or a panel (8px).
  const round = new Set();
  for (const element of document.querySelectorAll('body *')) {
    const box = element.getBoundingClientRect();
    const style = getComputedStyle(element);
    if (box.width < 8 || box.height < 8 || style.display === 'none' || style.visibility === 'hidden') continue;
    const radius = Math.max(parseFloat(style.borderTopLeftRadius) || 0, parseFloat(style.borderBottomRightRadius) || 0);
    const drawn = style.borderTopWidth !== '0px' || !/^(rgba\(0, 0, 0, 0\)|transparent)$/.test(style.backgroundColor);
    const circle = Math.abs(box.width - box.height) < 2;
    if (radius > 8.5 && drawn && !circle && !element.closest('.VPSwitch')) {
      round.add(`${element.tagName.toLowerCase()}.${String(element.getAttribute('class') ?? '').trim().split(/\s+/).slice(0, 3).join('.')} has corners of ${style.borderTopLeftRadius}`);
    }
  }
  return { width, scrollX: document.documentElement.scrollWidth - width, cut, round: [...round] };
};

const failures = [];
const browser = await chromium.launch(process.env.PLAYWRIGHT_CHROMIUM ? { executablePath: process.env.PLAYWRIGHT_CHROMIUM } : {});
const pages = [...sitePages().sort(), ...DOCS.filter((path) => fileFor(path))];
try {
  for (const width of WIDTHS) {
    const context = await browser.newContext({ viewport: { width, height: 900 } });
    const page = await context.newPage();
    for (const path of pages) {
      await page.goto(`http://127.0.0.1:${server.address().port}${path}`, { waitUntil: 'load' });
      await page.waitForTimeout(150); // the docs mount their nav bar after load
      const found = await page.evaluate(measure);
      if (found.scrollX > 0) failures.push(`${path} at ${width}px scrolls sideways by ${found.scrollX}px`);
      for (const item of found.cut.slice(0, 3)) failures.push(`${path} at ${width}px: ${item}, past the ${found.width}px edge`);
      if (width === WIDTHS.at(-1)) for (const item of found.round.slice(0, 3)) failures.push(`${path}: ${item}`);
    }
    await context.close();
  }
} finally {
  await browser.close();
  server.close();
}

if (failures.length > 0) {
  console.error(`check-layout: ${failures.length} problem(s)\n  ${failures.join('\n  ')}`);
  process.exit(1);
}
console.log(`check-layout: ${pages.length} pages at ${WIDTHS.join(', ')} px, no sideways scroll, nothing cut off at the right edge, no corner above 8px`);
