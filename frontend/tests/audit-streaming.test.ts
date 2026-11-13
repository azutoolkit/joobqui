import { afterEach, describe, expect, it, vi } from 'vitest'
import { createMockDriver } from '~/services/api/mockDriver'
import { MockSettings } from '~/mock/settings'
import { createLiveDriver } from '~/services/api/liveDriver'
import { createHttp } from '~/services/api/http'
import { ALL_FEATURES_ON, featureOn, type Capabilities } from '~/types/api'
import type { Setting } from '~/types/settings'
import { auditStreaming, shownValue } from '~/utils/settings'

const URL_NAME = 'JOOBQUI_SIEM_URL'
const TOKEN_NAME = 'JOOBQUI_SIEM_TOKEN'
const SIEM = { [URL_NAME]: 'https://siem.example.test/ingest', [TOKEN_NAME]: 'tok-123456' }
const MESSAGE = 'Streaming the audit log to a SIEM needs an Enterprise licence'

const setting = (over: Partial<Setting>): Setting => ({
  name: 'X', group: 'audit', label: 'X', type: 'string', help: '', store: 'database', apply: 'live', editable: true, locked: false,
  secret: false, set: false, value: null, default: null, source: 'default', options: [], min: null, max: null, pending_restart: false,
  updated_at: null, updated_by: null, ...over,
})
const urlItem = (set: boolean) => setting({ name: URL_NAME, type: 'url', set, value: set ? 'https://siem.example.test/ingest' : null })
const tokenItem = (set: boolean) => setting({ name: TOKEN_NAME, type: 'secret', secret: true, set })


describe('audit streaming capability', () => {
  it('is reported on by default and off when the console is tried without it', async () => {
    expect(ALL_FEATURES_ON.siem_streaming).toBe(true)
    const options = { latencyMs: [0, 0] as [number, number], failureRate: 0 }
    expect((await createMockDriver(options).capabilities()).features.siem_streaming).toBe(true)
    expect((await createMockDriver({ ...options, without: ['siem_streaming'] }).capabilities()).features.siem_streaming).toBe(false)
  })
})

describe('mock catalogue of audit streaming', () => {
  it('has the Audit streaming group between Alerts and Runtime, with a destination and a token that is never shown', () => {
    const settings = new MockSettings(() => 0)
    const list = settings.list()
    expect(list.groups.map((g) => g.id).slice(list.groups.findIndex((g) => g.id === 'alerts'), list.groups.findIndex((g) => g.id === 'runtime') + 1)).toEqual(['alerts', 'audit', 'runtime'])
    expect(list.groups.find((g) => g.id === 'audit')).toEqual({ id: 'audit', label: 'Audit streaming', critical: true })
    const items = list.items.filter((i) => i.group === 'audit')
    expect(items.map((i) => i.name)).toEqual([URL_NAME, TOKEN_NAME])
    expect(items.find((i) => i.name === URL_NAME)).toMatchObject({ type: 'url' })
    expect(items.find((i) => i.name === TOKEN_NAME)).toMatchObject({ type: 'secret', secret: true, set: false, value: null })
    settings.update(SIEM)
    const saved = settings.list().items
    expect(saved.find((i) => i.name === TOKEN_NAME)).toMatchObject({ set: true, value: null })
    expect(saved.find((i) => i.name === URL_NAME)).toMatchObject({ set: true, value: SIEM[URL_NAME] })
  })
})

describe('mock enforcement of the Enterprise licence', () => {
  const driver = (without: string[]) => createMockDriver({ latencyMs: [0, 0], failureRate: 0, without }).settings

  it('refuses a destination and token without the capability, and saves nothing', async () => {
    const api = driver(['siem_streaming'])
    await expect(api.update(SIEM)).rejects.toMatchObject({ code: 'enterprise_required', status: 403 })
    expect((await api.list()).items.filter((i) => i.group === 'audit').map((i) => i.set)).toEqual([false, false])
  })

  it('saves them with the capability, and lists the destination but never the token', async () => {
    const list = await driver([]).update(SIEM)
    expect(list.items.find((i) => i.name === URL_NAME)).toMatchObject({ set: true, value: SIEM[URL_NAME] })
    expect(list.items.find((i) => i.name === TOKEN_NAME)).toMatchObject({ set: true, value: null })
  })

  it('always lets both be cleared together, but refuses clearing just one without the capability', () => {
    let allowed = true
    const settings = new MockSettings(() => 0, () => allowed)
    settings.update(SIEM)
    allowed = false
    expect(() => settings.update({ [URL_NAME]: null })).toThrowError(expect.objectContaining({ code: 'enterprise_required', status: 403 }))
    const cleared = settings.update({ [URL_NAME]: null, [TOKEN_NAME]: null })
    expect(cleared.items.filter((i) => i.group === 'audit').map((i) => i.set)).toEqual([false, false])
  })
})

describe('live driver and a 403 enterprise_required', () => {
  afterEach(() => vi.unstubAllGlobals())

  it('turns the server answer into an ApiError with its code (pin: the mapping already exists)', async () => {
    const fetchStub = vi.fn().mockRejectedValue({ status: 403, data: { error: { code: 'enterprise_required', message: 'Audit streaming needs an Enterprise licence.' } } })
    vi.stubGlobal('$fetch', fetchStub)
    const api = createLiveDriver(createHttp(''), () => ({}) as never).settings
    await expect(api.update(SIEM)).rejects.toMatchObject({ code: 'enterprise_required', status: 403, message: 'Audit streaming needs an Enterprise licence.' })
    expect(fetchStub.mock.calls[0]![1]).toMatchObject({ method: 'PUT', body: { values: SIEM } })
  })
})

describe('auditStreaming', () => {
  it('is editable with nothing to say when the licence allows it', () => {
    expect(auditStreaming(true, [urlItem(true), tokenItem(true)])).toEqual({ editable: true, message: null, clear: null, environment: false })
  })

  it('explains why it is read-only, and offers to clear both names only when something is saved', () => {
    expect(auditStreaming(false, [urlItem(false), tokenItem(false)])).toEqual({ editable: false, message: MESSAGE, clear: null, environment: false })
    const clear = { [URL_NAME]: null, [TOKEN_NAME]: null }
    expect(auditStreaming(false, [tokenItem(true), urlItem(false)])).toEqual({ editable: false, message: MESSAGE, clear, environment: false })
    expect(auditStreaming(false, [urlItem(true)])).toEqual({ editable: false, message: MESSAGE, clear, environment: false })
    expect(auditStreaming(false, [])).toEqual({ editable: false, message: MESSAGE, clear: null, environment: false })
  })
})

describe('a destination set by the environment', () => {
  const locked = (name: string) => setting({ name, type: name === TOKEN_NAME ? 'secret' : 'url', secret: name === TOKEN_NAME, set: true, locked: true, editable: false })

  it('is not offered for removal (the server refuses to change a name the environment sets), and says where to remove it', () => {
    for (const items of [[locked(URL_NAME), tokenItem(true)], [urlItem(true), locked(TOKEN_NAME)], [locked(URL_NAME), locked(TOKEN_NAME)]]) {
      expect(auditStreaming(false, items)).toEqual({ editable: false, message: MESSAGE, clear: null, environment: true })
    }
  })

  it('is not reported for a destination saved in the console', () => {
    expect(auditStreaming(false, [urlItem(true), tokenItem(true)]).environment).toBe(false)
    expect(auditStreaming(true, [locked(URL_NAME)]).environment).toBe(false)
  })
})

describe('a server that does not report the capability', () => {
  it('has audit streaming off, like the other newer features', () => {
    const caps = { api_version: 1, versions: {}, features: { ...ALL_FEATURES_ON, siem_streaming: undefined }, limits: { max_page: 1, max_payload_bytes: 1 } } as Capabilities
    expect(featureOn(caps, 'siem_streaming')).toBe(false)
    expect(featureOn(null, 'siem_streaming')).toBe(true)
  })
})

describe('the token in the console', () => {
  it('shows what was typed, else nothing, never the saved secret', () => {
    expect(shownValue(tokenItem(true), { [TOKEN_NAME]: 'typed' })).toBe('typed')
    expect(shownValue(tokenItem(true), {})).toBe('')
  })
})
