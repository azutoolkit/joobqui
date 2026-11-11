import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { ALL_FEATURES_ON, ApiError, featureOn, planAllows, type Capabilities } from '~/types/api'
import { applyPlan, PRO_ENGINE_FEATURES } from '~/mock/plans'
import { failureMessage } from '~/utils/errors'
import { createMockDriver } from '~/services/api/mockDriver'

const base = (): Capabilities => ({ api_version: 1, versions: {}, features: { ...ALL_FEATURES_ON }, limits: { max_page: 200, max_payload_bytes: 1 } })

describe('what a plan unlocks', () => {
  it('locks nothing when the server reports no plan', () => {
    expect(planAllows(null, 'audit_export')).toBe(true)
    expect(planAllows(base(), 'sso')).toBe(true)
    expect(applyPlan(base(), undefined).plan).toBeUndefined()
  })

  it('unlocks SSO and audit export for Enterprise, neither for Pro or Community', () => {
    const on = (plan: 'community' | 'pro' | 'enterprise') => {
      const c = applyPlan(base(), plan)
      return [planAllows(c, 'sso'), planAllows(c, 'audit_export')]
    }
    expect(on('enterprise')).toEqual([true, true])
    expect(on('pro')).toEqual([false, false])
    expect(on('community')).toEqual([false, false])
  })

  it('takes the Pro engine away on Community only, and keeps it on Pro', () => {
    const community = applyPlan(base(), 'community')
    for (const flag of PRO_ENGINE_FEATURES) expect(featureOn(community, flag), flag).toBe(false)
    const pro = applyPlan(base(), 'pro')
    for (const flag of PRO_ENGINE_FEATURES) expect(featureOn(pro, flag), flag).toBe(true)
  })

  it('reads a lapsed licence as Community with the Pro engine it started with', () => {
    const lapsed = applyPlan(base(), 'enterprise', 'lapsed')
    expect(lapsed.plan).toMatchObject({ tier: 'community', lapsed: true, status: 'expired', max_users: 3 })
    expect(planAllows(lapsed, 'sso')).toBe(false)
    expect(planAllows(lapsed, 'audit_export')).toBe(false)
    expect(featureOn(lapsed, 'workflows')).toBe(true)
  })

  it('reports the plan through the mock driver, so the console can be tried on each', async () => {
    const driver = createMockDriver({ failureRate: 0, latencyMs: [0, 0], plan: 'enterprise' })
    const capabilities = await driver.capabilities()
    expect(capabilities.plan?.tier).toBe('enterprise')
    expect(planAllows(capabilities, 'audit_export')).toBe(true)
    const free = await createMockDriver({ failureRate: 0, latencyMs: [0, 0], plan: 'community' }).capabilities()
    expect(planAllows(free, 'audit_export')).toBe(false)
    expect(featureOn(free, 'workflows')).toBe(false)
  })
})

describe('a call the plan does not include', () => {
  it('is explained as a plan limit, not a failure', () => {
    const refused = new ApiError('audit_export_upgrade_required', 'This feature is not included in this deployment\'s plan.', 402)
    expect(failureMessage('Could not export', refused).title).toBe('Not included in your plan')
    expect(failureMessage('Could not export', new ApiError('internal_server_error', 'boom', 500)).title).toBe('Could not export')
  })
})

describe('the mock and the server agree', () => {
  it('turns off the same Pro flags as the server does without a Pro licence', () => {
    const source = readFileSync(new URL('../../src/services/api/server.cr', import.meta.url), 'utf8')
    const listed = /PRO_FEATURES = %w\[([^\]]+)\]/.exec(source)?.[1]?.split(/\s+/).filter(Boolean)
    expect(listed, 'PRO_FEATURES in server.cr').toBeDefined()
    expect([...PRO_ENGINE_FEATURES].filter((flag) => flag !== 'pro').sort()).toEqual([...listed!].sort())
  })
})
