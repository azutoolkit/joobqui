// The plan a visitor picked on the website (`/ui/?signup=1&plan=pro&billing=monthly|yearly`). It is kept in
// localStorage, not sessionStorage, because the email verification link opens in a new tab; it is a preference, never
// a secret.
export const PLAN_KEY = 'joobqui.plan'
export const BILLING_KEY = 'joobqui.billing'
export const SELF_SERVE_PLANS = ['pro'] as const
export const BILLING_INTERVALS = ['monthly', 'yearly'] as const
export type SelfServePlan = typeof SELF_SERVE_PLANS[number]
export type BillingInterval = typeof BILLING_INTERVALS[number]
export type SoldTier = SelfServePlan | 'enterprise'

// Starter and Team are retired: a link from the old pricing page opens sign-up with Pro.
const RETIRED_PLANS = ['starter', 'team']

const PRICES: Record<SoldTier, Partial<Record<BillingInterval, string>>> = {
  pro: { monthly: '$79 / month', yearly: '$790 / year' },
  enterprise: { yearly: '$4,788 / year' },
}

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
