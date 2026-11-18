import { describe, expect, it } from 'vitest'
import { trialDaysLeft } from '~/composables/useTrialStatus'

describe('trialDaysLeft', () => {
  const now = Date.UTC(2026, 10, 18, 12)
  const day = 86_400_000
  it('rounds up while the trial runs, and never says 0 before it ended', () => {
    expect(trialDaysLeft({ expires_at: now + 14 * day, ended: false }, now)).toBe(14)
    expect(trialDaysLeft({ expires_at: now + 13 * day + 1, ended: false }, now)).toBe(14)
    expect(trialDaysLeft({ expires_at: now + 60_000, ended: false }, now)).toBe(1)
  })
  it('is 0 once the key expired, whatever the flag says', () => {
    expect(trialDaysLeft({ expires_at: now - 1, ended: false }, now)).toBe(0)
    expect(trialDaysLeft({ expires_at: now + day, ended: true }, now)).toBe(0)
  })
})
