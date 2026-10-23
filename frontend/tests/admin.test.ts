import { describe, expect, it } from 'vitest'
import { createMockDriver } from '~/services/api/mockDriver'
import { createLiveDriver } from '~/services/api/liveDriver'
import type { Http } from '~/services/api/http'
import { auditExportUrl, auditQuery } from '~/utils/audit'

const mock = () => createMockDriver({ latencyMs: [0, 0], failureRate: 0 })

describe('audit query', () => {
  it('keeps only what is set, trimmed', () => {
    expect(auditQuery({ actor: ' ann ', action: '', outcome: 'denied', from: '2026-10-01' })).toEqual({ actor: 'ann', outcome: 'denied', from: '2026-10-01' })
    expect(auditQuery({}, 'csv')).toEqual({ format: 'csv' })
  })

  it('builds an export link for the selection, without paging', () => {
    expect(auditExportUrl({ actor: 'ann', cursor: 'abc', limit: 10 }, 'json')).toBe('/api/v1/audit?actor=ann&format=json')
  })
})

describe('live admin driver', () => {
  it('talks to the admin routes', async () => {
    const calls: string[] = []
    const http = (async (method: string, path: string, options?: { query?: unknown; body?: unknown }) => {
      calls.push(`${method} ${path} ${JSON.stringify(options?.query ?? options?.body ?? null)}`)
      return { items: [], next_cursor: null }
    }) as Http
    const api = createLiveDriver(http, () => ({}) as never).admin

    await api.audit.list({ actor: 'ann', outcome: 'failure' })
    await api.users.setRole(3, 'operator')
    await api.users.setActive(3, false)
    await api.tokens.create({ name: 'ci', role: 'viewer', expires_in_days: 30 })
    await api.tokens.revoke(7)

    expect(calls).toEqual([
      'GET /api/v1/audit {"actor":"ann","outcome":"failure"}',
      'PUT /api/v1/users/3 {"role":"operator"}',
      'PUT /api/v1/users/3 {"active":false}',
      'POST /api/v1/tokens {"name":"ci","role":"viewer","expires_in_days":30}',
      'DELETE /api/v1/tokens/7 null',
    ])
  })
})

describe('mock admin driver', () => {
  it('shows a new token once, and never in the list', async () => {
    const { admin } = mock()
    const made = await admin.tokens.create({ name: 'ci', role: 'viewer' })
    expect(made.secret).toMatch(/^jq_/)
    const listed = await admin.tokens.list()
    expect(JSON.stringify(listed)).not.toContain(made.secret)
    expect(listed.items[0]).toMatchObject({ name: 'ci', status: 'active' })
    expect((await admin.tokens.revoke(made.token.id)).status).toBe('revoked')
  })

  it('refuses to demote or deactivate the last active admin, and allows it with another', async () => {
    const { admin } = mock()
    await expect(admin.users.setRole(1, 'viewer')).rejects.toMatchObject({ status: 409 })
    await expect(admin.users.setActive(1, false)).rejects.toMatchObject({ status: 409 })
    await admin.users.setRole(2, 'admin')
    expect((await admin.users.setRole(1, 'viewer')).role).toBe('viewer')
  })

  it('records changes in the audit log and filters it', async () => {
    const { admin } = mock()
    await admin.users.setActive(3, false)
    const all = await admin.audit.list()
    expect(all.items[0]).toMatchObject({ action: 'user.deactivate', target: 'vera@example.com', outcome: 'success' })
    expect((await admin.audit.list({ outcome: 'failure' })).items.map((e) => e.actor)).toEqual(['mallory'])
    expect((await admin.audit.list({ actor: 'OLGA' })).items).toHaveLength(1)
  })
})
