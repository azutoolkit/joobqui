import { describe, expect, it } from 'vitest'
import { connectMessage } from '../utils/connectMessage'

describe('connectMessage', () => {
  it('says why an address was refused instead of the generic line', () => {
    expect(connectMessage('invalid_public_url')).toContain('https address')
    expect(connectMessage('invalid_public_url')).toContain('localhost')
    expect(connectMessage('https_origin_required')).toContain('https address')
  })
  it('keeps the portal-unreachable and generic wording', () => {
    expect(connectMessage('license_service_unavailable')).toContain('outbound network')
    expect(connectMessage('something_else')).toBe('Connecting to JoobQ did not complete. Get a new code.')
    expect(connectMessage(null)).toBeNull()
  })
})
