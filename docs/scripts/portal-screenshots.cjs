// Takes the portal screenshots of the documentation site (docs/site/public/screenshots/portal-*.webp) from the local
// stack of script/dev-console: its seeded "Local development" organization, nothing from a real portal. Light and dark,
// 2x, WebP. The connect shot looks up a code asked for with a random key; it is never approved, so nothing is registered.
//
//   script/dev-console                       # in one shell (PostgreSQL on 5432 and the builds it needs)
//   node docs/scripts/portal-screenshots.cjs # in another
const { chromium } = require('playwright');
const fs = require('fs');
const crypto = require('crypto');
const path = require('path');
const root = path.join(__dirname, '..', '..');
const out = path.join(root, 'docs', 'site', 'public', 'screenshots') + path.sep;
process.env.NODE_TLS_REJECT_UNAUTHORIZED = '0'; // the local stack's own CA, loopback only

async function userCode() {
  const key = crypto.randomBytes(32).toString('base64url');
  const res = await fetch('https://localhost:4443/v1/licensing/device/authorize', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ origin: 'https://jobs.example.com', name: 'Production', software_version: '0.1.0', public_key: key }),
  });
  const body = await res.json();
  if (!body.user_code) throw new Error('no code: ' + JSON.stringify(body));
  return body.user_code;
}

async function webp(page, png) {
  const data = 'data:image/png;base64,' + png.toString('base64');
  const url = await page.evaluate(async (src) => {
    const img = new Image();
    img.src = src;
    await img.decode();
    const c = document.createElement('canvas');
    c.width = img.width;
    c.height = img.height;
    c.getContext('2d').drawImage(img, 0, 0);
    return c.toDataURL('image/webp', 0.86);
  }, data);
  return Buffer.from(url.split(',')[1], 'base64');
}

(async () => {
  const password = fs.readFileSync(path.join(root, 'secrets', 'local-development', 'password'), 'utf8').trim();
  const b = await chromium.launch();
  const tool = await (await b.newContext()).newPage();
  await tool.goto('about:blank');
  for (const theme of ['light', 'dark']) {
    const c = await b.newContext({ viewport: { width: 1440, height: 1160 }, ignoreHTTPSErrors: true, deviceScaleFactor: 2, colorScheme: theme, reducedMotion: 'reduce' });
    await c.addInitScript((t) => { try { localStorage.setItem('joobqui.theme', t); } catch {} }, theme);
    const p = await c.newPage();
    await p.goto('https://localhost:4443/ui/', { waitUntil: 'networkidle' });
    await p.waitForTimeout(1500);
    const email = await p.$('input[type=email]');
    if (email) {
      await email.fill('developer@example.test');
      await p.fill('input[type=password]', password);
      await p.keyboard.press('Enter');
      await p.waitForTimeout(4000);
    }
    await p.goto('https://localhost:4443/ui/licensing', { waitUntil: 'networkidle' });
    await p.waitForTimeout(2000);
    fs.writeFileSync(out + 'portal-licensing-' + theme + '.webp', await webp(tool, await p.screenshot()));

    await p.setViewportSize({ width: 1440, height: 900 });
    await p.goto('https://localhost:4443/ui/connect', { waitUntil: 'networkidle' });
    await p.waitForTimeout(1500);
    const code = await userCode();
    const input = await p.$('main input');
    await input.fill(code);
    await p.getByRole('button', { name: 'Look up' }).click();
    await p.waitForTimeout(2500);
    fs.writeFileSync(out + 'portal-connect-' + theme + '.webp', await webp(tool, await p.screenshot()));
    await c.close();
  }
  await b.close();
  console.log('done');
})().catch((e) => { console.error(e); process.exit(1); });
