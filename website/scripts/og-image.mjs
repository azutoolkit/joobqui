// Draws public/og.png, the 1200x630 picture a link to the site shows in chats and social feeds (og:image and
// twitter:image in src/layouts/BaseLayout.astro). Run by hand when the mark or the line changes, then commit the PNG:
//
//   node scripts/og-image.mjs
//
// It needs a Chromium that Playwright can drive (`playwright` resolvable from here, or globally, as on the build
// machines of this repository). The site's own build does not run it and needs neither.
import { createRequire } from 'node:module'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, resolve } from 'node:path'

const here = dirname(fileURLToPath(import.meta.url))
const require = createRequire(import.meta.url)
const { chromium } = require('playwright')
const font = readFileSync(resolve(here, '../node_modules/@fontsource-variable/inter/files/inter-latin-wght-normal.woff2')).toString('base64')
// The mark of public/favicon.svg, without its tile.
const mark = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32" width="112" height="112"><rect width="32" height="32" rx="7" fill="#11161F"/><rect x="0.5" y="0.5" width="31" height="31" rx="6.5" fill="none" stroke="#2D3642"/><path d="M8 11h10M8 16h16M8 21h7" stroke="#19CEC6" stroke-width="2.5" stroke-linecap="round"/><circle cx="22" cy="21" r="2.5" fill="#E8EBF1"/></svg>`
const html = `<!doctype html><html><head><style>
@font-face { font-family: Inter; src: url(data:font/woff2;base64,${font}) format('woff2'); font-weight: 100 900; }
html, body { margin: 0; }
body { width: 1200px; height: 630px; box-sizing: border-box; padding: 84px 96px; background: #07090e; color: #E8EBF1;
  font-family: Inter, sans-serif; display: flex; flex-direction: column; justify-content: space-between;
  background-image: radial-gradient(900px 500px at 85% 10%, rgba(25, 206, 198, 0.16), transparent 70%); }
.brand { display: flex; align-items: center; gap: 28px; font-size: 64px; font-weight: 700; letter-spacing: -1.5px; }
h1 { margin: 0; font-size: 68px; line-height: 1.1; font-weight: 700; letter-spacing: -2px; max-width: 980px; }
h1 span { color: #19CEC6; }
p { margin: 0; font-size: 30px; color: #9AA6B8; }
</style></head><body>
<div class="brand">${mark}<span>JoobQ</span></div>
<h1>Job queues and <span>durable workflows</span>, first-class in Crystal</h1>
<p>Open-source queues · worker SDKs · self-hosted console</p>
</body></html>`

const browser = await chromium.launch(process.env.PLAYWRIGHT_CHROMIUM ? { executablePath: process.env.PLAYWRIGHT_CHROMIUM } : {})
const page = await browser.newPage({ viewport: { width: 1200, height: 630 }, deviceScaleFactor: 1 })
await page.setContent(html)
await page.evaluate(() => document.fonts.ready)
await page.screenshot({ path: resolve(here, '../public/og.png'), type: 'png' })
await browser.close()
console.log('public/og.png written')
