// The plan a visitor picked on the website (`/ui/?signup=1&plan=starter|team`). It is kept in localStorage, not
// sessionStorage, because the email verification link opens in a new tab; it is a preference, never a secret.
export const PLAN_KEY = 'joobqui.plan'
export const SELF_SERVE_PLANS = ['starter', 'team'] as const
export type SelfServePlan = typeof SELF_SERVE_PLANS[number]
export function parsePlan(value: string | null | undefined): SelfServePlan | null {
  return SELF_SERVE_PLANS.find(plan => plan === value) ?? null
}
export function rememberPlan(value: string | null | undefined): void {
  const plan = parsePlan(value)
  try { if (plan) localStorage.setItem(PLAN_KEY, plan) } catch { /* storage unavailable: no preselection */ }
}
export function readPlan(): SelfServePlan | null {
  try { return parsePlan(localStorage.getItem(PLAN_KEY)) } catch { return null }
}
/** Once a checkout starts or the licence is active, the website's choice has done its job. */
export function forgetPlan(): void {
  try { localStorage.removeItem(PLAN_KEY) } catch { /* storage unavailable */ }
}
