import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { CATALOG } from '../console/utils/catalog.generated'
import { TIER_OPTIONS, planPrice, type SoldTier } from '../console/utils/plan'

const read = (path: string) => readFileSync(new URL(path, import.meta.url), 'utf8')
const catalog = JSON.parse(read('../../catalog/pricing.json'))
const dollars = (cents: number) => `$${(cents / 100).toLocaleString('en-US', { minimumFractionDigits: cents % 100 ? 2 : 0 })}`

describe('the console prices come from catalog/pricing.json', () => {
  it('the generated copy equals the catalog', () => {
    expect(CATALOG).toEqual(catalog)
  })

  it('prices every tier and interval the catalog sells, and nothing else', () => {
    for (const [tier, spec] of Object.entries<any>(catalog.tiers)) {
      for (const interval of ['monthly', 'yearly'] as const) {
        const cents = spec.prices[interval]?.cents
        expect(planPrice(tier as SoldTier, interval)).toBe(cents === undefined ? null : `${dollars(cents)} / ${interval === 'monthly' ? 'month' : 'year'}`)
      }
    }
  })

  it('describes each tier from the catalog', () => {
    expect(TIER_OPTIONS).toEqual([
      { id: 'pro', name: 'Pro', seats: 'Unlimited console accounts · 1 deployment', sso: 'Up to 3 extra deployments (4 in all): $75 / month or $750 / year each, added by our team; more is Enterprise' },
      { id: 'enterprise', name: 'Enterprise', seats: 'Unlimited console accounts · 100 deployments', sso: 'SSO included · more deployments by quote' },
    ])
  })

  it('plan.ts and LicensingPanel.vue type no price of their own', () => {
    for (const file of ['../console/utils/plan.ts', '../console/components/LicensingPanel.vue']) {
      expect(read(file).match(/\$(?!0\b)\d[\d,]*/g), file).toBeNull()
    }
  })
})
