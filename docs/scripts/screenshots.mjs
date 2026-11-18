// Takes the console screenshots of the documentation site (docs/site/public/screenshots/*.webp) from the real console
// (frontend/) running in mock mode: synthetic data only, nothing from a real deployment. Light and dark, 2x.
//
//   (cd frontend && pnpm install && NUXT_PUBLIC_MOCK_MODE=true pnpm dev --port 3311 --host 127.0.0.1)   # in one shell
//   node docs/scripts/screenshots.mjs                                                                     # in another
//
// Environment: CONSOLE_URL (default http://127.0.0.1:3311), ONLY=overview,queues (a subset of the shots below).
// Needs Playwright with its Chromium (`playwright` from docs/node_modules, or a global install: NODE_PATH or
// `npm root -g`); it does not download a browser. Each shot is converted to WebP in the browser (canvas.toDataURL), so
// no image tool is needed either.
import { execSync } from 'node:child_process';
import { mkdirSync, statSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const out = join(here, '..', 'site', 'public', 'screenshots');
const base = (process.env.CONSOLE_URL || 'http://127.0.0.1:3311').replace(/\/$/, '');
const only = process.env.ONLY ? new Set(process.env.ONLY.split(',')) : null;

function loadPlaywright() {
  const require = createRequire(import.meta.url);
  const roots = [join(here, '..'), ...(process.env.NODE_PATH || '').split(':').filter(Boolean)];
  try {
    roots.push(execSync('npm root -g', { encoding: 'utf8' }).trim());
  } catch {
    /* no npm: only the local and NODE_PATH installs */
  }
  for (const root of roots) {
    try {
      return require(require.resolve('playwright', { paths: [root] }));
    } catch {
      /* try the next root */
    }
  }
  throw new Error('playwright is not installed (docs/node_modules, NODE_PATH or the global npm root)');
}

// Opens the first run of the Workflows page's Runs tab and one tab of its detail page; returns that tab.
async function openRun(page, tab) {
  const runs = page.locator('[role="tab"]:has-text("Runs")');
  if (await runs.count()) await runs.first().click();
  const link = page.locator('table a[href^="/workflows/"]').filter({ hasNotText: /schedules/i }).first();
  await link.waitFor({ timeout: 60000 });
  await link.click();
  await page.waitForURL(/\/workflows\/[^/]+$/);
  await page.waitForTimeout(1000);
  const target = page.locator(`[role="tab"]:has-text("${tab}")`).first();
  await target.click();
  await page.waitForTimeout(600);
  return target;
}

// name, path, what to wait for, and an optional step before the shot.
const SHOTS = [
  { name: 'overview', path: '/' },
  { name: 'queues', path: '/queues' },
  { name: 'jobs', path: '/jobs' },
  { name: 'dead-letters', path: '/dlq' },
  { name: 'workers', path: '/workers' },
  { name: 'workflows', path: '/workflows' },
  {
    name: 'workflow-runs',
    path: '/workflows',
    async before(page) {
      await page.locator('[role="tab"]:has-text("Runs")').first().click();
      await page.locator('table a[href^="/workflows/"]').first().waitFor({ timeout: 60000 });
    },
  },
  {
    name: 'workflow-graph',
    path: '/workflows',
    async before(page) {
      await openRun(page, 'Graph');
      await page.locator('[data-testid="graph"] .vue-flow__node').first().waitFor({ timeout: 30000 });
      // Bring the graph and its tabs into the viewport.
      await page.locator('[data-testid="graph"]').evaluate((el) => {
        el.scrollIntoView({ block: 'start' });
        window.scrollBy(0, -90);
      });
    },
  },
  // The same run's Timeline and History tabs, with the tab row at the top of the viewport.
  ...['Timeline', 'History'].map((tab) => ({
    name: `workflow-${tab.toLowerCase()}`,
    path: '/workflows',
    async before(page) {
      const opened = await openRun(page, tab);
      await opened.evaluate((el) => {
        el.scrollIntoView({ block: 'start' });
        window.scrollBy(0, -90);
      });
    },
  })),
  { name: 'schedules', path: '/schedules' },
  { name: 'alerts', path: '/alerts' },
  { name: 'access', path: '/access' },
  { name: 'audit', path: '/audit' },
  // One Settings tab each: the Licence card, the connections and the SDK gateway token.
  { name: 'settings', path: '/settings?tab=licence' },
  { name: 'settings-connections', path: '/settings?tab=connections' },
  { name: 'settings-security', path: '/settings?tab=security' },
];

const { chromium } = loadPlaywright();
mkdirSync(out, { recursive: true });
const browser = await chromium.launch();
let total = 0;
try {
  for (const theme of ['light', 'dark']) {
    const context = await browser.newContext({
      viewport: { width: 1440, height: 900 },
      deviceScaleFactor: 2,
      colorScheme: theme,
      reducedMotion: 'reduce',
    });
    await context.addInitScript((t) => {
      try {
        localStorage.setItem('joobqui.theme', t);
      } catch {
        /* the console falls back to its default theme */
      }
    }, theme);
    const page = await context.newPage();
    for (const shot of SHOTS) {
      if (only && !only.has(shot.name)) continue;
      await page.goto(base + shot.path, { waitUntil: 'networkidle', timeout: 120000 });
      await page.waitForTimeout(1500);
      if (shot.before) await shot.before(page);
      await page.waitForTimeout(1500);
      const png = await page.screenshot({ type: 'png' });
      // PNG -> WebP in the browser: a blank page, the PNG drawn on a canvas, exported at quality 0.8.
      const webp = await page.evaluate(async (b64) => {
        const img = new Image();
        img.src = `data:image/png;base64,${b64}`;
        await img.decode();
        const canvas = document.createElement('canvas');
        canvas.width = img.naturalWidth;
        canvas.height = img.naturalHeight;
        canvas.getContext('2d').drawImage(img, 0, 0);
        return canvas.toDataURL('image/webp', 0.8).split(',')[1];
      }, png.toString('base64'));
      const file = join(out, `${shot.name}-${theme}.webp`);
      writeFileSync(file, Buffer.from(webp, 'base64'));
      total += statSync(file).size;
      console.log(`screenshots: ${shot.name}-${theme}.webp (${Math.round(statSync(file).size / 1024)} KB)`);
    }
    await context.close();
  }
} finally {
  await browser.close();
}
console.log(`screenshots: ${Math.round(total / 1024)} KB written to ${out}`);
