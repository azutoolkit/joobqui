import { describe, expect, it } from 'vitest'
import { createMockDriver } from '~/services/api/mockDriver'
import { createLiveDriver } from '~/services/api/liveDriver'
import type { Http } from '~/services/api/http'
import { isPublicPath, tokenFromHash } from '~/utils/publicPaths'

describe('tokenFromHash', () => {
  it('reads the token a mailed link carries after the #', () => {
    expect(tokenFromHash('#token=abc123')).toBe('abc123')
    expect(tokenFromHash('token=abc123')).toBe('abc123')
    expect(tokenFromHash('#other=1&token=abc123')).toBe('abc123')
  })

  it('is null when there is none, or it is blank', () => {
    expect(tokenFromHash('')).toBeNull()
    expect(tokenFromHash('#')).toBeNull()
    expect(tokenFromHash('#token=')).toBeNull()
    expect(tokenFromHash('#token=%20')).toBeNull()
    expect(tokenFromHash('#nothing')).toBeNull()
  })
})

describe('isPublicPath', () => {
  it('lets the pages for people without a session stay where they are', () => {
    for (const path of ['/login', '/signup', '/forgot', '/reset', '/verify', '/reset/']) expect(isPublicPath(path)).toBe(true)
    for (const path of ['/', '/queues', '/workflows/wf-1', '/settings']) expect(isPublicPath(path)).toBe(false)
  })
})

describe('recovery in the live driver', () => {
  it('posts to the public routes with the fields the server reads', async () => {
    const calls: Array<[string, string, unknown]> = []
    const http = (async (method: string, path: string, options?: { body?: unknown }) => {
      calls.push([method, path, options?.body])
      return path === '/api/v1/accounts' ? { user: 'a@b.c', verification_required: true } : undefined
    }) as Http
    const api = createLiveDriver(http, () => ({}) as never)

    await api.recovery.requestReset('a@b.c')
    await api.recovery.resetPassword('tok', 'Passw0rd!x')
    await api.recovery.verifyEmail('tok', 'Passw0rd!x')
    await api.recovery.resendVerification('a@b.c')
    const created = await api.accounts.create('a@b.c', 'ada', 'Passw0rd!x')

    expect(calls).toEqual([
      ['POST', '/api/v1/password/forgot', { email: 'a@b.c' }],
      ['POST', '/api/v1/password/reset', { token: 'tok', password: 'Passw0rd!x' }],
      ['POST', '/api/v1/email/verify', { token: 'tok', password: 'Passw0rd!x' }],
      ['POST', '/api/v1/email/resend', { email: 'a@b.c' }],
      ['POST', '/api/v1/accounts', { email: 'a@b.c', username: 'ada', password: 'Passw0rd!x' }],
    ])
    expect(created).toEqual({ user: 'a@b.c', verification_required: true })
  })
})

describe('recovery in the mock driver', () => {
  it('answers like a server that needs no email check', async () => {
    const api = createMockDriver({ failureRate: 0, role: 'admin' })

    await expect(api.recovery.requestReset('a@b.c')).resolves.toBeUndefined()
    await expect(api.recovery.resetPassword('tok', 'Passw0rd!x')).resolves.toBeUndefined()
    await expect(api.recovery.verifyEmail('tok', 'Passw0rd!x')).resolves.toBeUndefined()
    await expect(api.recovery.resendVerification('a@b.c')).resolves.toBeUndefined()
    await expect(api.accounts.create(' A@B.c ', 'ada', 'Passw0rd!x')).resolves.toEqual({ user: 'a@b.c', verification_required: false })
  })
})
