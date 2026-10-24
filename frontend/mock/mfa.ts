import { ApiError } from '~/types/api'
import type { JoobqApi } from '~/services/api/contract'
import type { MfaSetup } from '~/types/security'

/** The one code the mock accepts, as the app would show it. Signing in as `mfa` asks for it. */
export const MOCK_CODE = '123456'
export const MOCK_SECRET = 'JBSWY3DPEHPK3PXP'

const CODES = 10
const recoveryCodes = () => Array.from({ length: CODES }, (_, i) => `MOCK-${String(i).padStart(4, '0')}-ABCD-EFGH`)

/** Two-factor authentication in memory, following the server's rules (codes shown once, a role that must have it cannot turn it off). */
export function createMockMfa(wait: () => Promise<void>, required: () => boolean): Pick<JoobqApi, 'mfa'> & { challenge(user: string): void; complete(challenge: string, code: string): Promise<void> } {
  let enabled = false
  let pending = false
  let left = 0
  const wrong = () => new ApiError('mfa_code_invalid', 'That code is not right.', 401)
  const right = (code: string) => code.replace(/[ -]/g, '') === MOCK_CODE

  return {
    mfa: {
      status: async () => (await wait(), { enabled, recovery_codes: left, required: required(), pending_setup: pending && !enabled }),
      setup: async (): Promise<MfaSetup> => {
        await wait()
        if (enabled) throw new ApiError('conflict', 'Two-factor authentication is already on; turn it off first.', 409)
        pending = true
        return { secret: MOCK_SECRET, uri: `otpauth://totp/JoobQ%20Console:demo%40example.com?secret=${MOCK_SECRET}&issuer=JoobQ%20Console&algorithm=SHA1&digits=6&period=30` }
      },
      enable: async (code) => {
        await wait()
        if (!pending || enabled) throw new ApiError('invalid_request', 'Start by asking for a secret.', 422)
        if (!right(code)) throw wrong()
        enabled = true
        left = CODES
        return recoveryCodes()
      },
      disable: async (code, password) => {
        await wait()
        if (required()) throw new ApiError('mfa_required_for_role', 'Accounts with this role must keep two-factor authentication on.', 403)
        if (!password) throw new ApiError('unauthenticated', 'That password is not right.', 401)
        if (!enabled || !right(code)) throw wrong()
        enabled = false
        pending = false
        left = 0
      },
      regenerateRecoveryCodes: async (code) => {
        await wait()
        if (!enabled || !right(code)) throw wrong()
        left = CODES
        return recoveryCodes()
      },
    },
    /** Signing in as `mfa` is the mock's account with a second factor. */
    challenge(user) {
      if (user.trim().toLowerCase() === 'mfa') throw new ApiError('mfa_required', 'Enter the code from your authenticator app, or a recovery code.', 401, { challenge: 'mock-challenge', expires_in: 300 })
    },
    async complete(challenge, code) {
      await wait()
      if (challenge !== 'mock-challenge' || !right(code)) throw wrong()
    },
  }
}
