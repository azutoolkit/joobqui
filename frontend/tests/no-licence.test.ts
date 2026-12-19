import { readdirSync, readFileSync, statSync } from 'node:fs'
import { extname, join, relative, sep } from 'node:path'
import { fileURLToPath } from 'node:url'
import { describe, expect, it } from 'vitest'
import { createLiveDriver } from '~/services/api/liveDriver'
import { createMockDriver } from '~/services/api/mockDriver'
import type { Http } from '~/services/api/http'

// The server has no licence: the console asks for none, offers no way to connect one, and builds one product.

const root = fileURLToPath(new URL('..', import.meta.url))
const SHIPPED = ['components', 'pages', 'layouts', 'composables', 'utils', 'plugins', 'middleware', 'services', 'stores', 'types', 'mock', 'app.vue', 'nuxt.config.ts']
const TEXT = new Set(['.vue', '.ts'])

function files(path: string, out: string[] = []): string[] {
  if (statSync(path).isFile()) {
    if (TEXT.has(extname(path))) out.push(path)
    return out
  }
  for (const entry of readdirSync(path)) files(join(path, entry), out)
  return out
}

const sources = SHIPPED.flatMap((source) => files(join(root, source))).map((path) => ({ file: relative(root, path).split(sep).join('/'), text: readFileSync(path, 'utf8') }))
const hits = (pattern: RegExp) => sources.filter((s) => pattern.test(s.text)).map((s) => s.file)

describe('a console without a licence', () => {
  it('reads the sources it ships', () => {
    const scanned = sources.map((s) => s.file)
    for (const file of ['pages/login.vue', 'pages/setup.vue', 'layouts/default.vue', 'services/api/liveDriver.ts', 'mock/settings.ts', 'nuxt.config.ts']) expect(scanned).toContain(file)
  })

  it('calls no licence, portal sign-in, connect or trial route', () => {
    expect(hits(/\/api\/v1\/license|\/saas\/|\/settings\/licence|\/setup\/(?:connect|trial)/)).toEqual([])
  })

  it('has no licence or setup-connect call in the contract, whichever driver answers', () => {
    const live = createLiveDriver((async () => ({})) as Http, () => ({}) as never)
    const mock = createMockDriver({ latencyMs: [0, 0], failureRate: 0 })
    for (const api of [live, mock]) {
      expect(Object.keys(api.settings).sort()).toEqual(['list', 'restart', 'test', 'update'])
      expect(Object.keys(api.setup).sort()).toEqual(['complete', 'status', 'test', 'verifyCode'])
    }
  })

  it('says nothing about a licence, a trial or a paid plan in what it shows', () => {
    // Whole words: a demo workflow may be called SubscriptionRenewalWorkflow.
    expect(hits(/licen[cs]e|\btrial\b|\bpaid\b|\bsubscription\b|\bEnterprise\b|\bportal\b/i)).toEqual([])
  })

  it('builds one product: the Nuxt configuration reads no product switch', () => {
    const config = sources.find((s) => s.file === 'nuxt.config.ts')!.text
    expect(config).not.toMatch(/CONTROL_PLANE|controlPlane/)
    expect(config).toContain("srcDir: '.'")
  })
})
