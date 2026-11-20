import { describe, expect, it } from 'vitest'
import { billingRedirect } from '../console/utils/billingRedirect'
import { consoleError } from '../console/utils/errors'

describe('billingRedirect', () => {
  it('accepts Stripe checkout and portal hosts', () => {
    expect(billingRedirect('https://checkout.stripe.com/c/pay/cs_live_x')).toBe('https://checkout.stripe.com/c/pay/cs_live_x')
    expect(billingRedirect('https://billing.stripe.com/p/session/x', null)).toBe('https://billing.stripe.com/p/session/x')
  })

  it('accepts the Stripe custom domain only when the portal names it', () => {
    expect(billingRedirect('https://pay.joobq.io/c/pay/cs_live_x', 'pay.joobq.io')).toBe('https://pay.joobq.io/c/pay/cs_live_x')
    expect(billingRedirect('https://pay.joobq.io/p/x', ' Pay.Joobq.io ')).toBe('https://pay.joobq.io/p/x')
    expect(() => billingRedirect('https://pay.joobq.io/c/pay/x')).toThrow('billing_redirect_invalid')
    expect(() => billingRedirect('https://pay.joobq.io/c/pay/x', null)).toThrow('billing_redirect_invalid')
  })

  it('refuses other hosts, lookalikes, http, credentials and ports', () => {
    for (const url of [
      'https://evil.example/c/pay/x',
      'https://pay.joobq.io.evil.example/x',
      'http://pay.joobq.io/c/pay/x',
      'https://user:pw@pay.joobq.io/x',
      'https://pay.joobq.io:8443/x',
      'https://checkout.stripe.com:8443/x',
    ]) expect(() => billingRedirect(url, 'pay.joobq.io')).toThrow('billing_redirect_invalid')
  })

  it('has a message for a refused address', () => {
    expect(consoleError(new Error('billing_redirect_invalid'))).not.toContain('could not be completed')
  })
})
