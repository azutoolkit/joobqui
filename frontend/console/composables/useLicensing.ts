import { useEnvironment } from './useEnvironment'
import { consoleError } from '../utils/errors'
import { billingRedirect } from '../utils/billingRedirect'
import { forgetPlan, readBilling, readPlan, type BillingInterval, type SelfServePlan } from '../utils/plan'
export interface LicensedDeployment {
  id: string
  origin: string
  disabled: boolean
  name?: string
  last_heartbeat_at?: string | null
  reported_users?: number
  reported_version?: string | null
  /** Copy signals of the last day: `instance_limit_exceeded` (more instances than the licence's limit at once), `multiple_networks`. */
  anomaly_flags?: string[]
  /** The server registered an installation key: its check-ins are signed. */
  signed_checkins?: boolean
}
/** An enrollment token for unattended installs (never the token itself, only its first characters). */
export interface EnrollmentToken {
  id: string
  name: string
  hint: string
  allowed_origin: string | null
  max_uses: number
  uses: number
  expires_at: string
  revoked: boolean
  active: boolean
  created_at: string
  last_used_at: string | null
}
export interface EnrollmentTokenInput { name: string; allowed_origin: string | null; expires_in_hours: number; max_uses: number }
export interface LicenseStatus {
  eligible: boolean
  status: string
  deployments: LicensedDeployment[]
  tier?: string
  max_users?: number
  max_deployments?: number
  sso_allowed?: boolean
  manual_override?: boolean
  paid_until?: string | null
  /** Tiers sold through Stripe Checkout; the others are contact-sales. */
  self_serve_tiers?: string[]
  /** The plans sold through Checkout, by Stripe lookup key (`pro_monthly`, `pro_yearly`, `enterprise_yearly`). */
  self_serve_plans?: string[]
  /** A Stripe customer exists, so the billing portal can open. */
  billing_portal?: boolean
  /** False before launch (JOOBQUI_CHECKOUT_MODE=closed): no plan can be bought yet; the trial can be started. Absent on an older portal: open. */
  checkout_open?: boolean
  /** The account's Stripe custom domain (`JOOBQUI_STRIPE_HOSTED_DOMAIN`), null when Stripe's own hosts are used: Checkout and portal addresses on it are followed. */
  billing_domain?: string | null
  /** Per-customer Pro key lifetime in days (null ⇒ platform default). Set by the platform team only. */
  pro_key_ttl_days?: number | null
  /** The Pro entitlement the next renewal would issue: "paid", "trial" or "none". */
  pro_key_type?: string
  /** Preview of the Pro key's expiry; recomputed each renewal, never stored. */
  pro_key_expires_at?: string | null
  /** Soft limit of instances per licence at the same time (0 = unlimited); above it a server is flagged, not refused. */
  max_instances?: number
  /** When the organization's running trial ends; null or absent when it is not on a trial. */
  trial_until?: string | null
  /** The organization's one trial was started already (running or over). */
  trial_used?: boolean
}
/** After Stripe Checkout returns (`?checkout=complete`), how often and how long the status is re-read. */
export const CHECKOUT_POLL_MS = 2000
export const CHECKOUT_POLL_LIMIT_MS = 60_000
/** The trial that was just started. `token` is null: a trial is not a key to copy, the server connects to the organization
 *  and is licensed by its check-ins; the Pro key each check-in carries is read only by servers and workers built before
 *  0.9.0 (a portal from before that still answers with a key). */
export interface ProKey {
  token: string | null
  type: string
  tier: string
  expires_at: string
}
export function useLicensing() {
  const scope = useEnvironment(), data = ref<LicenseStatus | null>(null)
  const proKey = ref<ProKey | null>(null)
  const tokens = ref<EnrollmentToken[]>([])
  // A token just made: shown once, here only.
  const createdToken = ref<{ token: string; enrollment_token: EnrollmentToken } | null>(null)
  const error = ref(''), pending = ref(false), notice = ref(''), confirming = ref(false)
  // Which Stripe page the browser is on its way to. It stays set while the browser leaves, so the buttons do not
  // come back to life under a page that is about to be replaced; coming back with Back clears it.
  const redirecting = ref<'checkout' | 'portal' | null>(null)
  if (import.meta.client) useEventListener(window, 'pageshow', (event: PageTransitionEvent) => { if (event.persisted) { redirecting.value = null; pending.value = false } })
  // The plan picked on the website before sign-up, offered first at checkout until one starts.
  const preferredPlan = ref<SelfServePlan | null>(import.meta.client ? readPlan() : null)
  const preferredBilling = ref<BillingInterval | null>(import.meta.client ? readBilling() : null)
  let request = 0, poll: ReturnType<typeof setTimeout> | undefined
  const canAdmin = computed(() => scope.identity.value?.role === 'admin' && !scope.identity.value.environment_id && !scope.demo.value)
  async function refresh() {
    const id = ++request, generation = scope.generation(); error.value = ''; pending.value = true
    if (scope.demo.value) {
      data.value = {
        eligible: true,
        status: 'active',
        tier: 'enterprise',
        max_users: 0,
        max_deployments: 10,
        sso_allowed: true,
        paid_until: new Date(Date.now() + 30 * 86400 * 1000).toISOString(),
        pro_key_ttl_days: 30,
        pro_key_type: 'paid',
        pro_key_expires_at: new Date(Date.now() + 30 * 86400 * 1000).toISOString(),
        deployments: [{ id: 'demo-dep-1', origin: 'https://joobqui.internal.example', disabled: false, name: 'Production VPC', reported_users: 8, reported_version: '0.1.0', last_heartbeat_at: new Date().toISOString() }],
      }
      pending.value = false
      return
    }
    try {
      const result = await scope.api<LicenseStatus>('/v1/licensing')
      if (id === request && generation === scope.generation()) { data.value = result; if (result.eligible) { forgetPlan(); preferredPlan.value = null; preferredBilling.value = null } }
      if (canAdmin.value) {
        const list = await scope.api<{ tokens: EnrollmentToken[] }>('/v1/licensing/enrollment-tokens').catch(() => ({ tokens: [] as EnrollmentToken[] }))
        if (id === request && generation === scope.generation()) tokens.value = list.tokens ?? []
      }
    }
    catch (e) { if (id === request && generation === scope.generation() && (e as Error).name !== 'AbortError') error.value = consoleError(e) }
    finally { if (id === request) pending.value = false }
  }
  async function command(action: 'checkout' | 'portal' | 'disable' | 'pro-key', value: string | { tier: string; billing: string } = '') {
    if (!canAdmin.value || pending.value) return
    if (action === 'pro-key') {
      const generation = scope.generation(); pending.value = true; error.value = ''; notice.value = ''
      try {
        const result = await scope.api<ProKey>('/v1/licensing/pro-token', { method: 'POST', body: JSON.stringify({ type: 'trial' }) })
        if (generation === scope.generation()) { proKey.value = result; notice.value = result.token ? 'A 14-day trial Pro key was issued. Copy it now and set it as JOOBQ_PRO_LICENSE on this organization\'s deployments: it works only there.' : 'Your 14-day trial has started. Connect one self-hosted server below: the trial licenses it until it ends.' }
      } catch (e) { if (generation === scope.generation() && (e as Error).name !== 'AbortError') error.value = consoleError(e) }
      finally { if (generation === scope.generation()) pending.value = false }
      // The organization is licensed now: read the status again so the page shows the trial and how to connect a server.
      if (proKey.value && !proKey.value.token && generation === scope.generation()) { const started = notice.value; await refresh(); notice.value = started }
      return
    }
    const generation = scope.generation(); pending.value = true; error.value = ''; notice.value = ''
    let leaving = false
    if (action === 'checkout' || action === 'portal') redirecting.value = action
    try {
      if (action === 'checkout') {
        forgetPlan(); preferredPlan.value = null; preferredBilling.value = null
        const choice = typeof value === 'string' ? { tier: value || 'pro' } : value
        const result = await scope.api<{ url: string }>('/v1/licensing/checkout', { method: 'POST', headers: { 'Idempotency-Key': crypto.randomUUID() }, body: JSON.stringify(choice) })
        if (generation === scope.generation()) { const target = billingRedirect(result.url, data.value?.billing_domain); leaving = true; window.location.assign(target) }
      } else if (action === 'portal') {
        const result = await scope.api<{ url: string }>('/v1/licensing/portal', { method: 'POST', headers: { 'Idempotency-Key': crypto.randomUUID() }, body: '{}' })
        if (generation === scope.generation()) { const target = billingRedirect(result.url, data.value?.billing_domain); leaving = true; window.location.assign(target) }
      } else {
        await scope.api(`/v1/licensing/deployments/${encodeURIComponent(String(value))}/disable`, { method: 'POST', body: '{}' })
        if (generation === scope.generation()) await refresh()
      }
    } catch (e) { if (generation === scope.generation() && (e as Error).name !== 'AbortError') error.value = consoleError(e) }
    finally { if (!leaving) { redirecting.value = null; if (generation === scope.generation()) pending.value = false } }
  }
  async function createToken(input: EnrollmentTokenInput) {
    if (!canAdmin.value || pending.value) return
    const generation = scope.generation(); pending.value = true; error.value = ''; notice.value = ''; createdToken.value = null
    try {
      const result = await scope.api<{ token: string; enrollment_token: EnrollmentToken }>('/v1/licensing/enrollment-tokens', { method: 'POST', body: JSON.stringify(input) })
      if (generation === scope.generation()) {
        createdToken.value = result
        tokens.value = [result.enrollment_token, ...tokens.value]
        notice.value = 'Enrollment token created. Copy it now: it is not shown again. Treat it as a secret.'
      }
    } catch (e) { if (generation === scope.generation() && (e as Error).name !== 'AbortError') error.value = consoleError(e) }
    finally { if (generation === scope.generation()) pending.value = false }
  }
  async function revokeToken(id: string) {
    if (!canAdmin.value || pending.value) return
    const generation = scope.generation(); pending.value = true; error.value = ''; notice.value = ''
    try {
      await scope.api(`/v1/licensing/enrollment-tokens/${encodeURIComponent(id)}/revoke`, { method: 'POST', body: '{}' })
      if (generation === scope.generation()) {
        tokens.value = tokens.value.map(t => (t.id === id ? { ...t, revoked: true, active: false } : t))
        if (createdToken.value?.enrollment_token.id === id) createdToken.value = null
        notice.value = 'Enrollment token revoked.'
      }
    } catch (e) { if (generation === scope.generation() && (e as Error).name !== 'AbortError') error.value = consoleError(e) }
    finally { if (generation === scope.generation()) pending.value = false }
  }
  async function copyToken() {
    if (createdToken.value) {
      await navigator.clipboard.writeText(createdToken.value.token)
      notice.value = 'Enrollment token copied. Pass it to the server as JOOBQUI_ENROLLMENT_TOKEN (a secret).'
    }
  }
  async function copyProKey() {
    if (proKey.value?.token) {
      await navigator.clipboard.writeText(proKey.value.token)
      notice.value = 'Pro key copied. Set it as JOOBQ_PRO_LICENSE on this organization\'s deployments.'
    }
  }
  // Stripe sends the customer back before its webhook may have arrived: re-read the status every 2 seconds for up to
  // a minute, until the licence is active. The session id Stripe appends is only removed from the address bar.
  async function confirmCheckout() {
    const url = new URL(window.location.href)
    if (url.searchParams.get('checkout') !== 'complete') return
    url.searchParams.delete('checkout'); url.searchParams.delete('session_id')
    history.replaceState(history.state, '', url.pathname + url.search + url.hash)
    confirming.value = true; notice.value = 'Payment received. Waiting for Stripe to confirm your subscription…'
    const started = Date.now(), generation = scope.generation()
    const tick = async () => {
      if (generation !== scope.generation()) { confirming.value = false; return }
      await refresh()
      if (data.value?.eligible) { confirming.value = false; notice.value = 'Your licence is active. Open your self-hosted server and sign in with JoobQ to connect it.'; return }
      if (Date.now() - started + CHECKOUT_POLL_MS > CHECKOUT_POLL_LIMIT_MS) { confirming.value = false; notice.value = 'Stripe has not confirmed the payment yet. Refresh this page in a few minutes; you were not charged twice.'; return }
      poll = setTimeout(() => { void tick() }, CHECKOUT_POLL_MS)
    }
    await tick()
  }
  watch([scope.organization, scope.identity, scope.demo], () => { ++request; proKey.value = null; createdToken.value = null; tokens.value = []; data.value = null; notice.value = ''; void refresh() })
  onMounted(() => { if (!scope.demo.value && new URLSearchParams(window.location.search).get('checkout') === 'complete') void confirmCheckout(); else void refresh() })
  onScopeDispose(() => { ++request; clearTimeout(poll) })
  return { scope, data, proKey, tokens, createdToken, error, pending, redirecting, notice, confirming, preferredPlan, preferredBilling, canAdmin, refresh, command, copyProKey, createToken, revokeToken, copyToken }
}
