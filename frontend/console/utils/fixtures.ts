import type { Identity } from '../types/console'
export const demoIdentity: Identity = { account_id: 1, organization_id: 'demo-acme', organization_locked: false, environment_id: null, role: 'admin', organizations: [{ id: 'demo-acme', slug: 'acme', name: 'Acme Systems', role: 'admin' }, { id: 'demo-labs', slug: 'labs', name: 'Acme Labs', role: 'viewer' }] }
