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
const mono = readFileSync(resolve(here, '../node_modules/@fontsource-variable/jetbrains-mono/files/jetbrains-mono-latin-wght-normal.woff2')).toString('base64')
// The mark of public/favicon.svg, drawn larger.
const mark = readFileSync(resolve(here, '../public/favicon.svg'), 'utf8').replace('<svg ', '<svg width="72" height="72" ')
// The site's own tokens (src/styles/global.css): the graphite canvas, ink, muted ink, a hairline and the one accent.
const html = `<!doctype html><html><head><style>
@font-face { font-family: Inter; src: url(data:font/woff2;base64,${font}) format('woff2'); font-weight: 100 900; }
@font-face { font-family: Mono; src: url(data:font/woff2;base64,${mono}) format('woff2'); font-weight: 100 800; }
html, body { margin: 0; }
body { width: 1200px; height: 630px; box-sizing: border-box; padding: 80px 96px; background: #0b0c0e; color: #f4f4f5;
  font-family: Inter, sans-serif; display: flex; flex-direction: column; justify-content: space-between;
  border: 1px solid #22252a; }
.brand { display: flex; align-items: center; gap: 22px; font-family: Mono, monospace; font-size: 44px; font-weight: 500; }
h1 { margin: 0; font-size: 76px; line-height: 1.06; font-weight: 600; letter-spacing: -2.4px; max-width: 880px; white-space: nowrap; }
p { margin: 0; padding-top: 28px; border-top: 1px solid #22252a; font-family: Mono, monospace; font-size: 24px; color: #8e95a2; }
</style></head><body>
<div class="brand">${mark}<span>JoobQ</span></div>
<h1>Background jobs and<br>durable sagas.<br>Self-hosted.</h1>
<p>Crystal on Redis · ten languages · operator console</p>
</body></html>`

const browser = await chromium.launch(process.env.PLAYWRIGHT_CHROMIUM ? { executablePath: process.env.PLAYWRIGHT_CHROMIUM } : {})
const page = await browser.newPage({ viewport: { width: 1200, height: 630 }, deviceScaleFactor: 1 })
await page.setContent(html)
await page.evaluate(() => document.fonts.ready)
await page.screenshot({ path: resolve(here, '../public/og.png'), type: 'png' })
await browser.close()
console.log('public/og.png written')
