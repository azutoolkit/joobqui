// Serves the generated console (`.output/public`) under /ui/ for the browser tests, the way the app serves it:
// a file or a directory index when there is one, otherwise the single-page shell (200.html) for client-side routes.
// A built site is ready the moment it is served; `nuxt dev` compiles each page on first visit, which made the 5 second
// waits of these tests depend on how slow the machine was.
import { createServer } from 'node:http'
import { existsSync, readFileSync, statSync } from 'node:fs'
import { extname, join, normalize, resolve, sep } from 'node:path'

const root = resolve(process.env.CONSOLE_E2E_ROOT ?? '.output/public')
const port = Number(process.argv[2] ?? process.env.CONSOLE_E2E_PORT ?? 3190)
const types = {
  '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.mjs': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8', '.json': 'application/json; charset=utf-8', '.svg': 'image/svg+xml', '.png': 'image/png',
  '.ico': 'image/x-icon', '.woff': 'font/woff', '.woff2': 'font/woff2', '.txt': 'text/plain; charset=utf-8', '.map': 'application/json',
}
// The portal's browser policy, read from the handler that sends it (src/handlers/control_plane/http.cr), so every
// browser test runs under the policy production sends: a script, style or request the policy refuses fails here.
const source = readFileSync(resolve(import.meta.dirname, '../../src/handlers/control_plane/http.cr'), 'utf8')
const block = source.match(/CONTENT_SECURITY_POLICY = \[([\s\S]*?)\]\.join/)
if (!block) { console.error('No CONTENT_SECURITY_POLICY in src/handlers/control_plane/http.cr'); process.exit(1) }
const policy = [...block[1].matchAll(/"([^"]+)"/g)].map(m => m[1]).join('; ')
const security = { 'Content-Security-Policy': policy, 'X-Frame-Options': 'DENY', 'X-Content-Type-Options': 'nosniff', 'Referrer-Policy': 'strict-origin-when-cross-origin' }
if (!existsSync(join(root, '200.html'))) {
  console.error(`No built console in ${root}: run NUXT_CONTROL_PLANE=true NUXT_APP_BASE_URL=/ui/ pnpm generate first`)
  process.exit(1)
}

const fileFor = (path) => {
  const target = normalize(join(root, path))
  if (target !== root && !target.startsWith(root + sep)) return null // never leave the build directory
  if (!existsSync(target)) return null
  const info = statSync(target)
  if (info.isFile()) return target
  const index = join(target, 'index.html')
  return info.isDirectory() && existsSync(index) ? index : null
}

createServer((request, response) => {
  const url = new URL(request.url ?? '/', 'http://localhost')
  let path
  try { path = decodeURIComponent(url.pathname) } catch { response.writeHead(400).end(); return }
  const send = (status, file) => {
    response.writeHead(status, { ...security, 'Content-Type': types[extname(file)] ?? 'application/octet-stream', 'Cache-Control': 'no-store' })
    response.end(request.method === 'HEAD' ? undefined : readFileSync(file))
  }
  if (path === '/ui' || path.startsWith('/ui/')) {
    const file = fileFor(path.slice('/ui'.length) || '/')
    return send(200, file ?? join(root, '200.html'))
  }
  // Anything else is an API call the test did not stub: a JSON answer the console already knows how to refuse.
  response.writeHead(404, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' })
  response.end(JSON.stringify({ error: { code: 'not_found', message: 'Not stubbed by the test' } }))
}).listen(port, '127.0.0.1', () => console.log(`console on http://127.0.0.1:${port}/ui/ from ${root}`))
