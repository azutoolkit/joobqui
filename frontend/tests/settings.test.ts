import { describe, expect, it } from 'vitest'
import { createMockDriver } from '~/services/api/mockDriver'
import { MockSettings } from '~/mock/settings'
import { createLiveDriver } from '~/services/api/liveDriver'
import type { Http } from '~/services/api/http'
import { ApiError } from '~/types/api'
import type { Setting } from '~/types/settings'
import { activeTab, changeFor, fieldErrors, groupSettings, shownValue, sourceLabel, testValues } from '~/utils/settings'

const setting = (over: Partial<Setting>): Setting => ({
  name: 'X', group: 'access', label: 'X', type: 'string', help: '', store: 'database', apply: 'restart', editable: true, locked: false,
  secret: false, set: false, value: null, default: null, source: 'default', options: [], min: null, max: null, pending_restart: false,
  updated_at: null, updated_by: null, ...over,
})

describe('settings navigation', () => {
  it('shows the category asked for when it exists, else the first one', () => {
    const tabs = [{ id: 'licence', label: 'Licence', section: 'Instance' }, { id: 'mail', label: 'Mail', section: 'Server' }]
    expect(activeTab(tabs, 'mail')).toBe('mail')
    expect(activeTab(tabs, 'billing')).toBe('licence')
    expect(activeTab(tabs, null)).toBe('licence')
    expect(activeTab([], 'mail')).toBe('')
  })

  it('offers only what the server manages: no read-only process settings, no portal names', () => {
    const list = new MockSettings(() => 0).list()
    expect(list.items.every((i) => i.store !== 'none')).toBe(true)
    for (const name of ['HOST', 'PORT', 'CRYSTAL_ENV', 'JOOBQ_ENV', 'LOG_LEVEL', 'JOOBQUI_UI_DIR', 'JOOBQUI_DEPLOYMENT_NAME']) {
      expect(list.items.find((i) => i.name === name)).toBeUndefined()
    }
    expect(groupSettings(list).map((g) => g.id)).toContain('runtime')
  })
})

describe('settings drafts', () => {
  it('sends only what changed: a secret only when replaced, null to go back to the default, never a locked field', () => {
    const items = [
      setting({ name: 'A', value: 'one', set: true }),
      setting({ name: 'B', secret: true, set: true }),
      setting({ name: 'C', value: 'same', set: true }),
      setting({ name: 'D', locked: true, editable: false, value: 'env', set: true }),
      setting({ name: 'E', value: 'x', set: true }),
      setting({ name: 'F' }),
    ]
    expect(changeFor(items, { A: ' two ', B: '', C: 'same', D: 'mine', E: null, F: null })).toEqual({ A: 'two', E: null })
    expect(changeFor(items, { B: 'new-secret', A: '' })).toEqual({ B: 'new-secret', A: null })
  })

  it('shows the draft, else the saved value, and never a secret', () => {
    expect(shownValue(setting({ value: 'saved' }), {})).toBe('saved')
    expect(shownValue(setting({ value: 'saved' }), { X: 'typed' })).toBe('typed')
    expect(shownValue(setting({ secret: true, set: true }), {})).toBe('')
    expect(sourceLabel(setting({ source: 'environment' }))).toBe('Set by the environment')
    expect(sourceLabel(setting({ default: '60' }))).toBe('Default (60)')
  })

  it('reads the per-field messages of a 422, and gives a test only its own unsaved values', () => {
    expect(fieldErrors(new ApiError('invalid_settings', 'no', 422, { fields: { SMTP_PORT: 'must be from 1 to 65535' } }))).toEqual({ SMTP_PORT: 'must be from 1 to 65535' })
    expect(fieldErrors(new ApiError('forbidden_role', 'no', 403))).toEqual({})
    const items = [setting({ name: 'REDIS_HOST', value: 'a' }), setting({ name: 'DATABASE_URL', secret: true }), setting({ name: 'SMTP_HOST' })]
    expect(testValues('redis', items, { REDIS_HOST: 'b', DATABASE_URL: 'postgres://x', SMTP_HOST: 'm' })).toEqual({ REDIS_HOST: 'b' })
    expect(testValues('postgres', items, { DATABASE_URL: 'postgres://x' })).toEqual({ DATABASE_URL: 'postgres://x' })
  })
})

describe('settings that a start left out', () => {
  it('are listed with their effect and never wait for a restart', () => {
    const settings = new MockSettings(() => 0)
    expect(settings.list().not_applied).toEqual([])
    settings.update({ JOOBQUI_SIGNUP: 'open' })
    settings.notApplied = [{ name: 'JOOBQUI_SIGNUP', reason: 'email verification could not be applied', effect: 'sign-up is CLOSED for this run' }]
    const list = settings.list()
    expect(list.items.find((i) => i.name === 'JOOBQUI_SIGNUP')).toMatchObject({ pending_restart: false, not_applied: expect.stringContaining('CLOSED') })
    expect(list.pending_restart).toEqual([])
  })
})

describe('mock settings', () => {
  const mock = (role: 'admin' | 'operator' = 'admin') => createMockDriver({ latencyMs: [0, 0], failureRate: 0, role })

  it('is for admins, groups the catalogue and locks what the environment sets', async () => {
    await expect(mock('operator').settings.list()).rejects.toMatchObject({ code: 'forbidden_role' })
    const list = await mock().settings.list()
    const groups = groupSettings(list).map((g) => g.id)
    expect(groups[0]).toBe('connections')
    const redis = list.items.find((i) => i.name === 'REDIS_HOST')!
    expect([redis.locked, redis.editable, redis.source]).toEqual([true, false, 'environment'])
    expect(list.items.find((i) => i.name === 'DATABASE_URL')).toMatchObject({ secret: true, set: true, value: null })
  })

  it('saves, says what waits for a restart, and clears it on restart', async () => {
    const api = mock().settings
    await expect(api.update({ SMTP_PORT: '70000', REDIS_HOST: 'x' })).rejects.toMatchObject({ code: 'invalid_settings', status: 422 })
    const saved = await api.update({ JOOBQUI_SIGNUP: 'Invite', SMTP_PORT: '2525' })
    expect(saved.pending_restart.map((p) => p.name)).toEqual(['JOOBQUI_SIGNUP'])
    expect(saved.items.find((i) => i.name === 'SMTP_PORT')).toMatchObject({ value: '2525', pending_restart: false, apply: 'live' })
    await api.restart()
    expect((await api.list()).pending_restart).toEqual([])
  })

  it('needs confirm to point the server at another database, and starts with a new boot id', async () => {
    const api = mock().settings
    await expect(api.update({ DATABASE_URL: 'postgres://u:p@other/db' })).rejects.toMatchObject({ code: 'invalid_settings', details: { fields: { DATABASE_URL: expect.stringContaining('confirm') } } })
    const saved = await api.update({ DATABASE_URL: 'postgres://u:p@other/db' }, true)
    expect(saved.pending_restart.map((p) => p.name)).toContain('DATABASE_URL')
    const before = saved.boot_id
    await api.restart()
    expect((await api.list()).boot_id).not.toBe(before)
  })

  it('disconnects and reconnects the licence by code', async () => {
    let t = 1_000_000
    const api = createMockDriver({ latencyMs: [0, 0], failureRate: 0, now: () => t }).settings
    expect((await api.licence()).connected).toBe(true)
    expect((await api.disconnect()).connected).toBe(false)
    const started = await api.reconnect()
    expect([started.status, started.user_code]).toEqual(['pending', 'WDJB-MJHT'])
    t += 3_000
    expect((await api.reconnectStatus()).status).toBe('connected')
    expect((await api.licence()).connected).toBe(true)
  })
})

describe('live settings driver', () => {
  it('talks to the settings routes', async () => {
    const calls: string[] = []
    const http = (async (method: string, path: string, options?: { body?: unknown }) => {
      calls.push(`${method} ${path} ${JSON.stringify(options?.body ?? null)}`)
      return {}
    }) as Http
    const api = createLiveDriver(http, () => ({}) as never).settings
    await api.list()
    await api.update({ SMTP_HOST: 'mail', JOOBQUI_SIGNUP: null })
    await api.update({ DATABASE_URL: 'postgres://x' }, true)
    await api.test('smtp', { SMTP_HOST: 'mail' }, 'ada@example.com')
    await api.restart()
    await api.licence()
    await api.disconnect(true)
    await api.reconnect()
    await api.reconnectStatus()
    expect(calls).toEqual([
      'GET /api/v1/settings null',
      'PUT /api/v1/settings {"values":{"SMTP_HOST":"mail","JOOBQUI_SIGNUP":null}}',
      'PUT /api/v1/settings {"values":{"DATABASE_URL":"postgres://x"},"confirm":true}',
      'POST /api/v1/settings/test/smtp {"values":{"SMTP_HOST":"mail"},"to":"ada@example.com"}',
      'POST /api/v1/settings/restart null',
      'GET /api/v1/settings/licence null',
      'POST /api/v1/settings/licence/disconnect {"force":true}',
      'POST /api/v1/settings/licence/reconnect null',
      'GET /api/v1/settings/licence/reconnect null',
    ])
  })
})
