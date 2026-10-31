import { demoEnvironments, demoIdentity } from './fixtures'
import type { ManagementResource, ManagementData } from '../types/management'
export function managementFixture(resource: ManagementResource, organization = 'demo-acme'): ManagementData {
  const observed_at = '2026-10-31T12:00:00Z'
  const rows: Record<ManagementResource, ManagementData> = {
    access: { observed_at, items: [{ id: '7', email: 'admin@example.test', name: 'Workspace administrator', role: 'admin', active: true }, { id: '8', email: 'operator@example.test', name: 'Operations engineer', role: 'operator', active: true }], next_offset: null },
    audit: { observed_at, items: [{ id: '1042', actor: 'account:7', action: 'settings.save', outcome: 'success', created_at: observed_at }, { id: '1041', actor: 'system:alerts', action: 'alert.observe:demo-rule', outcome: 'healthy', created_at: observed_at }], next_offset: null },
    security: { observed_at, items: [{ id: 'demo-token', account_id: '7', environment_id: 'demo-acme-0', created_at: observed_at, expires_at: '2026-11-30T12:00:00Z', revoked: false }], next_offset: null, policy: { shared_login: true, token_lifetime_days: 30, browser_session_minutes: 60, local_self_hosted_login: false, role: 'admin' } },
    alerts: { observed_at, items: [{ id: 'demo-rule', revision: 1, definition: { name: 'Dead-letter backlog', metric: 'dead', threshold: 10, enabled: true }, observation: { status: 'healthy', value: 0 }, observed_at }], next_offset: null },
    settings: { observed_at, organization: { id: organization, slug: organization === 'demo-acme' ? 'acme' : 'labs', name: demoIdentity.organizations.find(row => row.id === organization)?.name ?? 'Demo workspace', revision: 1 }, environments: demoEnvironments(organization).map(row => ({ id: row.id, slug: row.slug, name: row.name, status: row.status, credential_revision: row.credential_revision, revision: 1 })) },
  }
  return rows[resource]
}
