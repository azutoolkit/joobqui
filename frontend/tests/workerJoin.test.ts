import { describe, expect, it } from 'vitest'
import { createMockDriver } from '~/services/api/mockDriver'
import { createLiveDriver } from '~/services/api/liveDriver'
import type { Http } from '~/services/api/http'
import { ApiError } from '~/types/api'
import { DEFAULT_JOIN_DAYS, joinCommand, joinExpiry, validJoinDays } from '~/utils/workerJoin'

describe('worker join tokens', () => {
  it('builds a command with only the address and the token', () => {
    const command = joinCommand('https://jobs.example.com/', 'jq_join_abc')
    expect(command).toContain('-e JOOBQUI_URL=https://jobs.example.com \\')
    expect(command).toContain('-e JOOBQUI_JOIN_TOKEN=jq_join_abc')
    expect(command).toContain('--worker')
    expect(command).toContain('--no-healthcheck')
    expect(command).not.toMatch(/REDIS|DATABASE_URL|SESSION_SECRET|PAYLOAD/)
    expect(validJoinDays('')).toBe(true)
    expect(validJoinDays('365')).toBe(true)
    expect(validJoinDays('0')).toBe(false)
    expect(validJoinDays('366')).toBe(false)
    expect(validJoinDays('1.5')).toBe(false)
  })

  it('makes a token that expires in 90 days unless "never" is chosen', () => {
    expect(DEFAULT_JOIN_DAYS).toBe('90')
    expect(joinExpiry(DEFAULT_JOIN_DAYS, false)).toEqual({ expires_in_days: 90 })
    expect(joinExpiry(' 7 ', false)).toEqual({ expires_in_days: 7 })
    expect(joinExpiry(DEFAULT_JOIN_DAYS, true)).toEqual({})
  })

  it('mock: shows the token once, lists only its hint, revokes, caps at 50, admins only', async () => {
    const api = createMockDriver({ latencyMs: [0, 0], failureRate: 0 }).workerJoin
    const made = await api.create({ name: 'edge-1', expires_in_days: 7 })
    expect(made.secret).toMatch(/^jq_join_[0-9a-f]{64}$/)
    expect(made.token.hint).toBe(made.secret.slice(8, 12))
    const listed = await api.list()
    expect(JSON.stringify(listed)).not.toContain(made.secret)
    expect(listed[0]!.name).toBe('edge-1')
    expect((await api.revoke(made.token.id)).status).toBe('revoked')
    await expect(api.create({ name: 'bad\nname' })).rejects.toBeInstanceOf(ApiError)
    await expect(api.create({ name: 'ok', expires_in_days: 400 })).rejects.toMatchObject({ status: 422 })
    for (let i = 0; i < 49; i++) await api.create({ name: `w${i}` })
    await expect(api.create({ name: 'one-too-many' })).rejects.toMatchObject({ status: 409 })
    const viewer = createMockDriver({ latencyMs: [0, 0], failureRate: 0, role: 'operator' }).workerJoin
    await expect(viewer.list()).rejects.toMatchObject({ code: 'forbidden_role' })
  })

  it('live: talks to the join token routes', async () => {
    const calls: string[] = []
    const http = (async (method: string, path: string, options?: { body?: unknown }) => {
      calls.push(`${method} ${path} ${JSON.stringify(options?.body ?? null)}`)
      return { items: [] }
    }) as Http
    const api = createLiveDriver(http, () => ({}) as never).workerJoin
    await api.list()
    await api.create({ name: 'edge-1', expires_in_days: 30 })
    await api.revoke(4)
    expect(calls).toEqual([
      'GET /api/v1/worker-join-tokens null',
      'POST /api/v1/worker-join-tokens {"name":"edge-1","expires_in_days":30}',
      'POST /api/v1/worker-join-tokens/4/revoke null',
    ])
  })
})
