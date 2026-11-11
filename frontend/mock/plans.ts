import type { Capabilities, Plan } from '~/types/api'

/** The licence plans the mock can simulate (`?plan=` on the URL). */
export type MockPlan = 'community' | 'pro' | 'enterprise'

/**
 * Flags a server forces off without a JoobQ Pro licence: `PRO_FEATURES` in `src/services/api/server.cr`, which this mirrors
 * (a spec keeps the two lists equal). Community has no Pro key, so these are off.
 */
export const PRO_ENGINE_FEATURES = [
  'pro', 'workflows', 'signals', 'queries', 'time_travel', 'latency_percentiles', 'latency_by_queue', 'search_attributes',
  'workflow_schedules', 'workflow_versioning', 'continue_as_new', 'workflow_updates', 'workflow_replay', 'workflow_build_ids', 'workflow_scopes',
] as const satisfies readonly (keyof Capabilities['features'])[]

/** What each plan unlocks: `docs/tiers.yml` declares the same, and a check compares it with the server's `Tier`. */
const PLANS: Record<MockPlan, Plan> = {
  community: { tier: 'community', features: [], sso: false, max_users: 3, status: 'active', lapsed: false },
  pro: { tier: 'pro', features: [], sso: false, max_users: 0, status: 'active', lapsed: false },
  enterprise: { tier: 'enterprise', features: ['audit_export'], sso: true, max_users: 0, status: 'active', lapsed: false },
}

/**
 * The capabilities a server on `plan` reports. Community has no Pro engine. A lapsed licence reads as Community (its limits
 * and features) but keeps the Pro engine it started with: a server only drops it at its next start. No plan: nothing is
 * reported and nothing is locked.
 */
export function applyPlan(capabilities: Capabilities, plan: MockPlan | undefined, license: 'ok' | 'lapsed' = 'ok'): Capabilities {
  if (!plan) return capabilities
  const lapsed = license === 'lapsed'
  const shown: Plan = lapsed ? { ...PLANS.community, status: 'expired', lapsed: true, grace_until: null } : { ...PLANS[plan] }
  const features = { ...capabilities.features }
  if (plan === 'community' && !lapsed) for (const flag of PRO_ENGINE_FEATURES) features[flag] = false
  return { ...capabilities, features, plan: shown }
}
