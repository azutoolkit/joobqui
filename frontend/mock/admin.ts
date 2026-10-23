import type { ApiToken, AuditEvent, AuditFilter, Member } from '~/types/admin'
import { ApiError, type Page } from '~/types/api'
import type { AdminApi } from '~/services/api/contract'
import { auditQuery } from '~/utils/audit'

const DAY = 86_400_000

/** In-memory accounts, tokens and audit events for mock mode; it follows the server's rules (one active admin stays, tokens show once). */
export function createMockAdmin(now: () => number, wait: () => Promise<void>): AdminApi {
  const t = now()
  const members: Member[] = [
    { id: 1, email: 'demo@example.com', username: 'demo', role: 'admin', active: true, created_at: t - 90 * DAY },
    { id: 2, email: 'olga@example.com', username: 'olga', role: 'operator', active: true, created_at: t - 30 * DAY },
    { id: 3, email: 'vera@example.com', username: 'vera', role: 'viewer', active: true, created_at: t - 3 * DAY },
  ]
  const tokens: ApiToken[] = [
    { id: 1, name: 'ci-deploys', role: 'operator', created_by: 'demo@example.com', created_at: t - 20 * DAY, expires_at: t + 70 * DAY, last_used_at: t - 3_600_000, revoked_at: null, status: 'active' },
  ]
  const events: AuditEvent[] = [
    { id: 1, at: t - 2 * DAY, actor: 'olga@example.com', role: 'operator', client: '10.0.0.7', action: 'POST /queues/default/pause', target: '/queues/default/pause', detail: null, outcome: 'success', request_id: 'mock-1' },
    { id: 2, at: t - DAY, actor: 'vera@example.com', role: 'viewer', client: '10.0.0.9', action: 'POST /dlq/purge', target: '/dlq/purge', detail: null, outcome: 'denied', request_id: 'mock-2' },
    { id: 3, at: t - 3_600_000, actor: 'mallory', role: '', client: '203.0.113.5', action: 'session.sign_in', target: 'mallory', detail: null, outcome: 'failure', request_id: 'mock-3' },
  ]
  let nextEvent = 4
  let nextToken = 2

  const record = (actor: string, action: string, target: string, detail: string | null = null) =>
    events.push({ id: nextEvent++, at: now(), actor, role: 'admin', client: 'local', action, target, detail, outcome: 'success', request_id: `mock-${nextEvent}` })
  const statusOf = (token: ApiToken): ApiToken['status'] => (token.revoked_at ? 'revoked' : token.expires_at && token.expires_at <= now() ? 'expired' : 'active')
  const page = <T>(items: T[]): Page<T> => ({ items, next_cursor: null })
  const member = (id: number) => members.find((m) => m.id === id) ?? Promise.reject(new ApiError('not_found', 'No such account', 404))
  const lastAdmin = (m: Member) => m.role === 'admin' && m.active && members.filter((o) => o.id !== m.id && o.role === 'admin' && o.active).length === 0
  const refuse = () => new ApiError('conflict', 'This is the last active admin; make another account an admin first.', 409)

  return {
    audit: {
      list: async (filter: AuditFilter = {}) => {
        await wait()
        const q = auditQuery(filter)
        const from = q.from ? Date.parse(String(q.from)) : -Infinity
        const to = q.to ? Date.parse(String(q.to)) + DAY - 1 : Infinity
        const has = (text: string, part: unknown) => !part || text.toLowerCase().includes(String(part).toLowerCase())
        return page(events.filter((e) => has(e.actor, q.actor) && has(e.action, q.action) && (!q.outcome || e.outcome === q.outcome) && e.at >= from && e.at <= to).reverse())
      },
      exportUrl: (filter, format) => `data:text/plain,mock-export-${format}-${encodeURIComponent(JSON.stringify(auditQuery(filter)))}`,
    },
    users: {
      list: async () => (await wait(), page([...members])),
      setRole: async (id, role) => {
        await wait()
        const m = await member(id)
        if (role !== 'admin' && lastAdmin(m)) throw refuse()
        record('demo@example.com', 'user.role', m.email, `${m.role} -> ${role}`)
        m.role = role
        return { ...m }
      },
      resetMfa: async (id) => {
        await wait()
        const m = await member(id)
        record('demo@example.com', 'mfa.reset', `account ${id}`, 'factor removed, sessions ended')
        return { reset: true, sessions_ended: m.active }
      },
      setActive: async (id, active) => {
        await wait()
        const m = await member(id)
        if (!active && lastAdmin(m)) throw refuse()
        record('demo@example.com', active ? 'user.activate' : 'user.deactivate', m.email)
        m.active = active
        return { ...m }
      },
    },
    tokens: {
      list: async () => (await wait(), page(tokens.map((tk) => ({ ...tk, status: statusOf(tk) })).reverse())),
      create: async ({ name, role, expires_in_days }) => {
        await wait()
        if (!name.trim()) throw new ApiError('invalid_request', 'name is required', 422)
        const token: ApiToken = { id: nextToken++, name: name.trim(), role, created_by: 'demo@example.com', created_at: now(), expires_at: expires_in_days ? now() + expires_in_days * DAY : null, last_used_at: null, revoked_at: null, status: 'active' }
        tokens.push(token)
        record('demo@example.com', 'token.create', token.name, `id ${token.id}; ${role}`)
        return { token: { ...token }, secret: `jq_mock${String(token.id).padStart(4, '0')}${'0123456789abcdef'.repeat(3)}` }
      },
      revoke: async (id) => {
        await wait()
        const token = tokens.find((tk) => tk.id === id)
        if (!token) throw new ApiError('not_found', 'No such token', 404)
        token.revoked_at ??= now()
        record('demo@example.com', 'token.revoke', token.name, `id ${id}`)
        return { ...token, status: 'revoked' }
      },
    },
  }
}
