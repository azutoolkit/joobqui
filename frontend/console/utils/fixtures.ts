import type { Environment, Fleet, Identity, Workflow } from '../types/console'
export const demoIdentity: Identity = { account_id: 1, organization_id: 'demo-acme', organization_locked: false, environment_id: null, role: 'admin', organizations: [{ id: 'demo-acme', slug: 'acme', name: 'Acme Systems', role: 'admin' }, { id: 'demo-labs', slug: 'labs', name: 'Acme Labs', role: 'viewer' }] }
export function demoEnvironments(org: string): Environment[] {
  return ['Production · US East', 'Production · Europe', 'Staging'].map((name, i) => ({ id: `${org}-${i}`, organization_id: org, slug: ['production-us', 'production-eu', 'staging'][i]!, name, status: i === 2 ? 'disconnected' : 'connected', credential_revision: 1, observation: { level: i === 0 ? 'Durable' : 'Weak', reasons: [i === 0 ? 'appendfsync_always' : 'weaker_aof_fsync'], connected: i !== 2, observed_at: '2026-10-31T12:00:00Z', used_memory_bytes: [167772160, 100663296, 33554432][i], maxmemory_bytes: 536870912, maxmemory_policy: 'noeviction' } }))
}
export function demoFleet(environments: Environment[]): Fleet {
  return { observed_at: '2026-10-31T12:00:00Z', partial_failure: environments.some(e => e.status !== 'connected'), environments: environments.map((environment, i) => ({ environment, observed_at: '2026-10-31T12:00:00Z', error: environment.status === 'connected' ? null : 'telemetry_unavailable', counters: environment.status === 'connected' ? { processed_total: [2846132, 1845240][i] ?? 2846132, completed_total: [2825900, 1839421][i] ?? 2825900, retries_total: 421, delayed: [24, 8][i] ?? 24, dead: [12, 3][i] ?? 12 } : null })) }
}
export const demoWorkflows: Workflow[] = [{ id: 'order-fulfilment-042', name: 'Order fulfilment', status: 'running', description: 'A deterministic, read-only example. No customer workflow code is executed.', nodes: [
  { id: 'intake', label: 'Accept order', kind: 'Activity', status: 'completed', duration: '124 ms', x: 0, y: 140, dependsOn: [] },
  { id: 'inventory', label: 'Reserve inventory', kind: 'Activity', status: 'completed', duration: '218 ms', x: 245, y: 20, dependsOn: ['intake'] },
  { id: 'risk', label: 'Risk assessment', kind: 'Activity', status: 'completed', duration: '342 ms', x: 245, y: 260, dependsOn: ['intake'] },
  { id: 'payment', label: 'Authorize payment', kind: 'Activity', status: 'completed', duration: '680 ms', x: 490, y: 140, dependsOn: ['inventory', 'risk'] },
  { id: 'approval', label: 'Await approval', kind: 'Signal', status: 'running', duration: 'Waiting for signal', x: 735, y: 140, dependsOn: ['payment'] },
  { id: 'fulfil', label: 'Ship order', kind: 'Child workflow', status: 'pending', duration: 'Not started', x: 980, y: 140, dependsOn: ['approval'] },
  { id: 'notify', label: 'Notify customer', kind: 'Activity', status: 'pending', duration: 'Not started', x: 1225, y: 140, dependsOn: ['fulfil'] },
] }]
