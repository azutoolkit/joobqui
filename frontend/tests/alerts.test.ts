import { beforeEach, describe, expect, it, vi } from 'vitest'
import { createPinia, setActivePinia } from 'pinia'
import { createMockDriver } from '~/services/api/mockDriver'
import { createLiveDriver } from '~/services/api/liveDriver'
import { setApi } from '~/services/api/registry'
import type { Http, HttpMethod } from '~/services/api/http'
import { useAlertStore } from '~/stores/useAlertStore'
import { ApiError } from '~/types/api'
import { channelFields, channelInput, channelProblem, emptyChannelForm, formatSeconds, formFromChannel, ruleCondition, severityVariant } from '~/utils/alerts'

beforeEach(() => {
  vi.stubGlobal('useRuntimeConfig', () => ({ public: { mockMode: true } }))
  setActivePinia(createPinia())
})

describe('rule text', () => {
  it('writes the condition in one line, with the duration when there is one', () => {
    expect(ruleCondition({ metric: 'error_rate_trend', operator: 'greater_than', threshold: 5, duration_seconds: 300 })).toBe('error_rate_trend > 5 for 5m')
    expect(ruleCondition({ metric: 'current_size', operator: 'less_than_or_equal', threshold: 0, duration_seconds: 0 })).toBe('current_size <= 0')
    expect(ruleCondition({ metric: 'x', operator: 'weird', threshold: 1, duration_seconds: 45 })).toBe('x weird 1 for 45s')
  })

  it('formats durations in the largest whole unit', () => {
    expect([formatSeconds(30), formatSeconds(90), formatSeconds(120), formatSeconds(7200), formatSeconds(5400)]).toEqual(['30s', '90s', '2m', '2h', '90m'])
  })

  it('colours severities', () => {
    expect(['info', 'warning', 'error', 'critical'].map((s) => severityVariant(s as never))).toEqual(['muted', 'warning', 'danger', 'danger'])
  })
})

describe('channel form', () => {
  it('asks only for what a kind of channel uses', () => {
    expect(channelFields('email')).toMatchObject({ email: true, url: false, secret: false })
    expect(channelFields('slack')).toMatchObject({ email: false, url: true, urlRequired: true, secret: false })
    expect(channelFields('pagerduty')).toMatchObject({ url: true, urlRequired: false, secret: true, secretLabel: 'Integration key' })
    expect(channelFields('webhook')).toMatchObject({ url: true, urlRequired: true, secret: true })
  })

  it('sends a new channel whole', () => {
    const form = { ...emptyChannelForm(), name: ' ops ', kind: 'webhook' as const, url: ' https://example.com/in ', secret: 's3cret', min_severity: 'error' as const }
    expect(channelInput(form, false)).toEqual({ name: 'ops', kind: 'webhook', enabled: true, min_severity: 'error', url: 'https://example.com/in', secret: 's3cret' })
  })

  it('leaves a blank URL and key out of an edit, so the server keeps the saved ones', () => {
    const channel = { id: 3, name: 'ops', kind: 'webhook' as const, enabled: true, min_severity: 'info' as const, email: null, url_host: 'example.com', has_secret: true }
    const form = formFromChannel(channel)
    expect(form.url).toBe('') // the server never sends them back
    expect(form.secret).toBe('')
    const input = channelInput({ ...form, name: 'renamed' }, true)
    expect(input).toEqual({ name: 'renamed', enabled: true, min_severity: 'info' })
    expect('url' in input || 'secret' in input || 'kind' in input).toBe(false)
    expect(channelInput({ ...form, secret: 'rotated' }, true).secret).toBe('rotated')
  })

  it('sends an email address for an email channel and nothing for URL fields', () => {
    const form = { ...emptyChannelForm(), name: 'mail', kind: 'email' as const, email: ' a@b.co ', url: 'https://ignored.example' }
    expect(channelInput(form, false)).toEqual({ name: 'mail', kind: 'email', enabled: true, min_severity: 'info', email: 'a@b.co' })
  })

  it('names what is missing before anything is sent', () => {
    const base = emptyChannelForm()
    expect(channelProblem(base, false)).toBe('Give the channel a name')
    expect(channelProblem({ ...base, name: 'x' }, false)).toBe('Enter the webhook URL')
    expect(channelProblem({ ...base, name: 'x', url: 'http://example.com' }, false)).toBe('The URL must start with https://')
    expect(channelProblem({ ...base, name: 'x', url: 'https://example.com' }, false)).toBeNull()
    expect(channelProblem({ ...base, name: 'x', kind: 'pagerduty' }, false)).toBe('Enter the PagerDuty integration key')
    expect(channelProblem({ ...base, name: 'x', kind: 'pagerduty' }, true)).toBeNull()
    expect(channelProblem({ ...base, name: 'x', kind: 'email', email: 'nope' }, false)).toBe('Enter a valid email address')
    expect(channelProblem({ ...base, name: 'x', kind: 'email', email: 'a@b.co' }, false)).toBeNull()
    expect(channelProblem({ ...base, name: 'x', url: 'https://example.com' }, true)).toBeNull()
  })
})

describe('alert store (mock backend)', () => {
  const install = (failureRate = 0) => setApi(createMockDriver({ latencyMs: [0, 0], failureRate, now: () => 1_800_000_000_000 }))

  it('loads the overview, the rules and what a rule may use', async () => {
    install()
    const store = useAlertStore()
    await store.load()

    expect(store.loaded).toBe(true)
    expect(store.overview!.active).toHaveLength(1)
    expect(store.overview!.summary.active).toBe(1)
    expect(store.rules.length).toBeGreaterThan(0)
    expect(store.options!.operators.map((o) => o.id)).toContain('greater_than')
  })

  it('creates a rule, and acknowledges an alert', async () => {
    install()
    const store = useAlertStore()
    await store.load()
    const before = store.rules.length

    await store.createRule({ name: 'Mine', metric: 'error_rate_trend', operator: 'greater_than', threshold: 1, severity: 'critical', duration_seconds: 0 })
    expect(store.rules).toHaveLength(before + 1)
    expect(store.rules.find((r) => r.name === 'Mine')!.builtin).toBe(false)

    await store.acknowledge(store.overview!.active[0]!.id)
    expect(store.overview!.active[0]!.status).toBe('acknowledged')
    expect(store.overview!.active[0]!.acknowledged_by).toBe('demo')
  })

  it('switches a rule at once and puts it back when the server refuses', async () => {
    install(1)
    const store = useAlertStore()
    store.rules = [{ id: 'r', name: 'R', description: '', metric: 'm', operator: 'greater_than', threshold: 1, duration_seconds: 0, severity: 'info', queue: null, enabled: true, created_at: 0, builtin: false }]

    const pending = store.setRuleEnabled('r', false)
    expect(store.rules[0]!.enabled).toBe(false)
    await expect(pending).rejects.toBeInstanceOf(ApiError)
    expect(store.rules[0]!.enabled).toBe(true)
  })

  it('keeps a channel to its host and a flag for the key, never the URL or the key', async () => {
    install()
    const store = useAlertStore()
    await store.saveChannel(null, { name: 'ops', kind: 'slack', url: 'https://hooks.slack.com/services/T/B/very-secret', secret: 'also-secret' })

    expect(store.channels).toHaveLength(1)
    expect(store.channels[0]).toMatchObject({ name: 'ops', kind: 'slack', url_host: 'hooks.slack.com', has_secret: true })
    expect(JSON.stringify(store.channels)).not.toMatch(/very-secret|also-secret/)

    await store.saveChannel(store.channels[0]!.id, { name: 'renamed', kind: 'slack' })
    expect(store.channels[0]).toMatchObject({ name: 'renamed', url_host: 'hooks.slack.com', has_secret: true }) // left out, so kept

    expect((await store.testChannel(store.channels[0]!.id)).ok).toBe(true)
    await store.removeChannel(store.channels[0]!.id)
    expect(store.channels).toHaveLength(0)
  })

  it('refuses a plain http URL and a duplicate name like the server does', async () => {
    install()
    const store = useAlertStore()
    await expect(store.saveChannel(null, { name: 'a', kind: 'slack', url: 'http://example.com/x' })).rejects.toMatchObject({ code: 'invalid_request' })
    await store.saveChannel(null, { name: 'a', kind: 'email', email: 'a@b.co' })
    await expect(store.saveChannel(null, { name: 'A', kind: 'email', email: 'a@b.co' })).rejects.toMatchObject({ code: 'conflict' })
  })
})

describe('live driver routes', () => {
  it('calls the alert and channel endpoints of the API contract', async () => {
    const calls: string[] = []
    const http = (async (method: HttpMethod, path: string, options?: { body?: unknown }) => {
      calls.push(`${method} ${path}${options?.body ? ` ${JSON.stringify(options.body)}` : ''}`)
      return path.endsWith('/rules') || path === '/api/v1/notification-channels' ? { items: [] } : {}
    }) as Http
    const api = createLiveDriver(http, () => ({}) as never)

    await api.alerts.overview()
    await api.alerts.rules()
    await api.alerts.createRule({ name: 'n', metric: 'm', operator: 'greater_than', threshold: 1, severity: 'info', duration_seconds: 0 })
    await api.alerts.setRuleEnabled('r 1', false)
    await api.alerts.deleteRule('r 1')
    await api.alerts.acknowledge('a/1')
    await api.notificationChannels.list()
    await api.notificationChannels.update(4, { enabled: false })
    await api.notificationChannels.test(4)
    await api.notificationChannels.remove(4)

    expect(calls).toEqual([
      'GET /api/v1/alerts',
      'GET /api/v1/alerts/rules',
      'POST /api/v1/alerts/rules {"name":"n","metric":"m","operator":"greater_than","threshold":1,"severity":"info","duration_seconds":0}',
      'PUT /api/v1/alerts/rules/r%201 {"enabled":false}',
      'DELETE /api/v1/alerts/rules/r%201',
      'POST /api/v1/alerts/a%2F1/acknowledge',
      'GET /api/v1/notification-channels',
      'PUT /api/v1/notification-channels/4 {"enabled":false}',
      'POST /api/v1/notification-channels/4/test',
      'DELETE /api/v1/notification-channels/4',
    ])
  })
})
