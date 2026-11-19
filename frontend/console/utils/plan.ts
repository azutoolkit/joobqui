// The plan a visitor picked on the website (`/ui/?signup=1&plan=pro&billing=monthly|yearly`). It is kept in
// localStorage, not sessionStorage, because the email verification link opens in a new tab; it is a preference, never
// a secret.
import { CATALOG } from './catalog.generated'

export const PLAN_KEY = 'joobqui.plan'
export const BILLING_KEY = 'joobqui.billing'
export const SELF_SERVE_PLANS = ['pro'] as const
export const BILLING_INTERVALS = ['monthly', 'yearly'] as const
export type SelfServePlan = typeof SELF_SERVE_PLANS[number]
export type BillingInterval = typeof BILLING_INTERVALS[number]
export type SoldTier = keyof typeof CATALOG.tiers

// Starter and Team are retired: a link from the old pricing page opens sign-up with Pro.
const RETIRED_PLANS = ['starter', 'team']

// Amounts, limits and names come from catalog/pricing.json (edit it, then `node script/catalog.mjs generate`), never typed here.
interface CatalogTier {
  name: string
  limits: { seats: string | number; deployments: number; sso: boolean }
  prices: Partial<Record<BillingInterval, { cents: number }>>
  extra_deployment?: { max: number | null; prices: Record<BillingInterval, { cents: number }> }
}
const TIERS: Record<SoldTier, CatalogTier> = CATALOG.tiers
const EACH: Record<BillingInterval, string> = { monthly: 'month', yearly: 'year' }
const usd = (cents: number) => `$${(cents / 100).toLocaleString('en-US', { minimumFractionDigits: cents % 100 ? 2 : 0 })}`
const plural = (count: number) => `${count} deployment${count === 1 ? '' : 's'}`

const PRICES: Record<SoldTier, Partial<Record<BillingInterval, string>>> = Object.fromEntries(
  Object.entries(TIERS).map(([tier, spec]) => [
    tier,
    Object.fromEntries(Object.entries(spec.prices).map(([interval, price]) => [interval, `${usd(price.cents)} / ${EACH[interval as BillingInterval]}`])),
  ]),
) as Record<SoldTier, Partial<Record<BillingInterval, string>>>

/** The tier cards of the licensing panel: name, what the licence allows, and what it adds. */
export const TIER_OPTIONS = Object.entries(TIERS).map(([id, tier]) => ({
  id,
  name: tier.name,
  seats: `${tier.limits.seats === 'unlimited' ? 'Unlimited' : tier.limits.seats} console accounts · ${plural(tier.limits.deployments)}`,
  sso: tier.extra_deployment
    ? `${tier.extra_deployment.max ? `Up to ${tier.extra_deployment.max} extra deployments (${tier.limits.deployments + tier.extra_deployment.max} in all)` : 'Additional deployments, as many as you need'}: ${usd(tier.extra_deployment.prices.monthly.cents)} / month or ${usd(tier.extra_deployment.prices.yearly.cents)} / year each, added by our team${tier.extra_deployment.max ? '; more is Enterprise' : ''}`
    : `${tier.limits.sso ? 'SSO included · ' : ''}more deployments by quote`,
}))

export function parsePlan(value: string | null | undefined): SelfServePlan | null {
  if (value && RETIRED_PLANS.includes(value)) return 'pro'
  return SELF_SERVE_PLANS.find(plan => plan === value) ?? null
}
export function parseBilling(value: string | null | undefined): BillingInterval | null {
  return BILLING_INTERVALS.find(interval => interval === value) ?? null
}
export function planPrice(tier: SoldTier, interval: BillingInterval): string | null {
  return PRICES[tier][interval] ?? null
}
export function rememberPlan(value: string | null | undefined, billing?: string | null): void {
  const plan = parsePlan(value)
  const interval = parseBilling(billing)
  try {
    if (!plan) return
    localStorage.setItem(PLAN_KEY, plan)
    // A link without a billing period must not inherit the one an earlier link chose.
    if (interval) localStorage.setItem(BILLING_KEY, interval)
    else localStorage.removeItem(BILLING_KEY)
  } catch { /* storage unavailable: no preselection */ }
}
export function readPlan(): SelfServePlan | null {
  try { return parsePlan(localStorage.getItem(PLAN_KEY)) } catch { return null }
}
export function readBilling(): BillingInterval | null {
  try { return parseBilling(localStorage.getItem(BILLING_KEY)) } catch { return null }
}
/** Once a checkout starts or the licence is active, the website's choice has done its job. */
export function forgetPlan(): void {
  try { localStorage.removeItem(PLAN_KEY); localStorage.removeItem(BILLING_KEY) } catch { /* storage unavailable */ }
}
