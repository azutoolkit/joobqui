import { describe, expect, it } from 'vitest'
import { managementRequest } from '../console/utils/managementRequest'

describe('tenant management routes', () => {
  it('renames the organization with PUT /v1/tenant/settings and only name and revision', () => {
    expect(managementRequest('settings', { action: 'save', body: { name: 'Renamed', revision: 2 } })).toEqual({ path: '/v1/tenant/settings', method: 'PUT', body: { name: 'Renamed', revision: 2 } })
  })
  it('saves a member role with PUT /v1/tenant/access/:id and keeps the role it was given', () => {
    expect(managementRequest('access', { action: 'save', id: '8', body: { email: 'op@example.test', role: 'operator' } })).toEqual({ path: '/v1/tenant/access/8', method: 'PUT', body: { email: 'op@example.test', role: 'operator' } })
  })
  it('addresses a new member by email, which the server looks the account up by', () => {
    expect(managementRequest('access', { action: 'save', body: { email: 'new+ops@example.test', role: 'viewer' } }).path).toBe('/v1/tenant/access/new')
  })
  it('removes a member and revokes a token with DELETE', () => {
    expect(managementRequest('access', { action: 'remove', id: '8', body: {} })).toMatchObject({ path: '/v1/tenant/access/8', method: 'DELETE' })
    expect(managementRequest('security', { action: 'revoke', id: 'tok a', body: {} })).toMatchObject({ path: '/v1/tenant/security/tokens/tok%20a', method: 'DELETE' })
  })
  it('issues organization-wide tokens with an empty body', () => {
    expect(managementRequest('security', { action: 'create', body: {} })).toEqual({ path: '/v1/tenant/security/tokens', method: 'POST', body: {} })
  })
})
