import { describe, expect, it } from 'vitest'
import { createLiveDriver } from '~/services/api/liveDriver'
import { createMockDriver } from '~/services/api/mockDriver'
import type { Http } from '~/services/api/http'
import { ApiError } from '~/types/api'
import { MOCK_CODE } from '~/mock/mfa'
import { groupSecret, recoveryCodesFile } from '~/utils/mfa'
import { ssoErrorMessage, ssoStartUrl } from '~/utils/sso'

describe('ApiError and a second factor', () => {
  it('reads the challenge out of an mfa_required answer', () => {
    const error = new ApiError('mfa_required', 'Enter the code', 401, { challenge: 'abc', expires_in: 300 })

    expect(error.mfaRequired).toBe(true)
    expect(error.mfaChallenge).toBe('abc')
    expect(error.unauthenticated).toBe(true)
  })

  it('has no challenge when there is none, or it is not text', () => {
    expect(new ApiError('mfa_required', '', 401).mfaChallenge).toBeNull()
    expect(new ApiError('mfa_required', '', 401, { challenge: 5 }).mfaChallenge).toBeNull()
    expect(new ApiError('unauthenticated', '', 401).mfaRequired).toBe(false)
  })
})

describe('two-factor authentication in the live driver', () => {
  it('calls the routes with the fields the server reads and unwraps the recovery codes', async () => {
    const calls: Array<[string, string, unknown]> = []
    const http = (async (method: string, path: string, options?: { body?: unknown }) => {
      calls.push([method, path, options?.body])
      if (path === '/api/v1/mfa/enable' || path === '/api/v1/mfa/recovery-codes') return { recovery_codes: ['AAAA-BBBB-CCCC-DDDD'] }
      if (path === '/api/v1/session') return { user: 'ada', expires_at: null, role: 'admin' }
      return undefined
    }) as Http
    const api = createLiveDriver(http, () => ({}) as never)

    await api.mfa.status()
    await api.mfa.setup()
    expect(await api.mfa.enable('123456')).toEqual(['AAAA-BBBB-CCCC-DDDD'])
    await api.mfa.disable('123456', 'pw')
    expect(await api.mfa.regenerateRecoveryCodes('123456')).toEqual(['AAAA-BBBB-CCCC-DDDD'])
    await api.admin.users.resetMfa(7)
    const session = await api.session.completeMfa('chal', '123456')

    expect(session.role).toBe('admin')
    expect(calls).toEqual([
      ['GET', '/api/v1/mfa', undefined],
      ['POST', '/api/v1/mfa/setup', undefined],
      ['POST', '/api/v1/mfa/enable', { code: '123456' }],
      ['POST', '/api/v1/mfa/disable', { code: '123456', password: 'pw' }],
      ['POST', '/api/v1/mfa/recovery-codes', { code: '123456' }],
      ['POST', '/api/v1/users/7/mfa/reset', undefined],
      ['POST', '/api/v1/session/mfa', { challenge: 'chal', code: '123456' }],
      ['GET', '/api/v1/session', undefined],
    ])
  })
})

describe('two-factor authentication in the mock driver', () => {
  const driver = () => createMockDriver({ latencyMs: [0, 0], failureRate: 0 })

  it('asks the account called mfa for a second step, and refuses a wrong code', async () => {
    const api = driver()

    await expect(api.session.login('ada', 'pw')).resolves.toMatchObject({ user: 'ada' })
    const refused = await api.session.login('mfa', 'pw').catch((e) => e as ApiError)
    expect(refused).toBeInstanceOf(ApiError)
    expect((refused as ApiError).mfaRequired).toBe(true)
    await expect(api.session.completeMfa((refused as ApiError).mfaChallenge!, '000000')).rejects.toMatchObject({ code: 'mfa_code_invalid' })
    await expect(api.session.completeMfa('another', MOCK_CODE)).rejects.toMatchObject({ code: 'mfa_code_invalid' })
    await expect(api.session.completeMfa((refused as ApiError).mfaChallenge!, MOCK_CODE)).resolves.toMatchObject({ role: 'admin' })
  })

  it('enrols in two steps, shows the recovery codes once, and turns off with a password and a code', async () => {
    const api = driver()

    expect(await api.mfa.status()).toMatchObject({ enabled: false, recovery_codes: 0, pending_setup: false })
    await expect(api.mfa.enable(MOCK_CODE)).rejects.toMatchObject({ code: 'invalid_request' }) // no secret asked for yet
    const setup = await api.mfa.setup()
    expect(setup.uri).toContain(`secret=${setup.secret}`)
    expect(await api.mfa.status()).toMatchObject({ pending_setup: true })

    await expect(api.mfa.enable('000000')).rejects.toMatchObject({ code: 'mfa_code_invalid' })
    const codes = await api.mfa.enable(MOCK_CODE)
    expect(codes).toHaveLength(10)
    expect(new Set(codes).size).toBe(10)
    expect(await api.mfa.status()).toMatchObject({ enabled: true, recovery_codes: 10, pending_setup: false })
    await expect(api.mfa.setup()).rejects.toMatchObject({ status: 409 })

    await expect(api.mfa.disable(MOCK_CODE, '')).rejects.toMatchObject({ code: 'unauthenticated' })
    await api.mfa.disable(MOCK_CODE, 'pw')
    expect(await api.mfa.status()).toMatchObject({ enabled: false })
  })

  it('resets another account, which the audit log then shows', async () => {
    const api = driver()

    expect(await api.admin.users.resetMfa(2)).toEqual({ reset: true, sessions_ended: true })
    const events = await api.admin.audit.list({ action: 'mfa.reset' })
    expect(events.items[0]).toMatchObject({ action: 'mfa.reset', target: 'account 2' })
    await expect(api.admin.users.resetMfa(99)).rejects.toMatchObject({ status: 404 })
  })
})

describe('single sign-on helpers', () => {
  it('explains a refusal in words, and treats an unknown word as a failure', () => {
    expect(ssoErrorMessage('denied')).toContain('not allowed')
    expect(ssoErrorMessage('unverified')).toContain('verified')
    expect(ssoErrorMessage('unavailable')).toContain('not available')
    expect(ssoErrorMessage('something-new')).toBe(ssoErrorMessage('failed'))
    expect(ssoErrorMessage(undefined)).toBeNull()
    expect(ssoErrorMessage('')).toBeNull()
    expect(ssoErrorMessage(['x'])).toBeNull()
  })

  it('points the button at the server, whatever the API base is', () => {
    expect(ssoStartUrl('')).toBe('/api/v1/auth/oidc/start')
    expect(ssoStartUrl('https://console.example.com/')).toBe('https://console.example.com/api/v1/auth/oidc/start')
  })
})

describe('mfa display helpers', () => {
  it('groups the secret by four and writes the recovery codes one to a line', () => {
    expect(groupSecret('ABCDEFGHIJKLMNOP')).toBe('ABCD EFGH IJKL MNOP')
    expect(groupSecret('abcd efgh ij')).toBe('abcd efgh ij')
    const file = recoveryCodesFile(['AAAA-BBBB-CCCC-DDDD', 'EEEE-FFFF-GGGG-HHHH'], 'ada@example.com')
    expect(file).toContain('ada@example.com')
    expect(file.split('\n')).toContain('EEEE-FFFF-GGGG-HHHH')
  })
})
