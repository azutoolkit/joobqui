import { describe, expect, it } from 'vitest'
import { signupBody } from '../console/utils/signup'
import { consoleError } from '../console/utils/errors'

describe('the sign-up request', () => {
  it('sends the fields trimmed and the terms box as accept_terms', () => {
    expect(signupBody(' ada@example.test ', ' ada_admin ', ' pass ', ' Acme ', true)).toEqual({
      email: 'ada@example.test', username: 'ada_admin', password: ' pass ', organization_name: 'Acme', accept_terms: true,
    })
  })

  it('does not turn an unticked box into an acceptance', () => {
    expect(signupBody('a@b.test', 'abc', 'p', 'O', false).accept_terms).toBe(false)
  })

  it('explains a refusal for the Terms in words that name them', () => {
    const message = consoleError(new Error('terms_not_accepted'))
    expect(message).toContain('Terms of Service')
    expect(message).toContain('Privacy Policy')
  })
})
