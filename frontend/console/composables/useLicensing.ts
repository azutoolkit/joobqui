import { useEnvironment } from './useEnvironment'
import { consoleError } from '../utils/errors'
import { forgetPlan, readPlan, type SelfServePlan } from '../utils/plan'
export interface LicensedDeployment {
  id: string
  origin: string
  disabled: boolean
  name?: string
  last_heartbeat_at?: string | null
  reported_users?: number
  reported_version?: string | null
}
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
  /** A Stripe customer exists, so the billing portal can open. */
  billing_portal?: boolean
}
/** After Stripe Checkout returns (`?checkout=complete`), how often and how long the status is re-read. */
export const CHECKOUT_POLL_MS = 2000
export const CHECKOUT_POLL_LIMIT_MS = 60_000
export interface InstanceCredential {
  deployment_id: string
  organization_id: string
  client_secret: string
  callback_uri: string
  license_key?: string
}
export function useLicensing() {
  const scope = useEnvironment(), data = ref<LicenseStatus | null>(null), credential = ref<InstanceCredential | null>(null)
  const error = ref(''), pending = ref(false), notice = ref(''), confirming = ref(false)
  // The plan picked on the website before sign-up, offered first at checkout until one starts.
  const preferredPlan = ref<SelfServePlan | null>(import.meta.client ? readPlan() : null)
  let request = 0, poll: ReturnType<typeof setTimeout> | undefined
  const canAdmin = computed(() => scope.identity.value?.role === 'admin' && !scope.identity.value.environment_id && !scope.demo.value)
  async function refresh() {
    const id = ++request, generation = scope.generation(); error.value = ''; pending.value = true
    if (scope.demo.value) {
      data.value = {
        eligible: true,
        status: 'active',
        tier: 'team',
        max_users: 25,
        max_deployments: 3,
        sso_allowed: true,
        paid_until: new Date(Date.now() + 30 * 86400 * 1000).toISOString(),
        deployments: [{ id: 'demo-dep-1', origin: 'https://joobqui.internal.example', disabled: false, name: 'Production VPC', reported_users: 8, reported_version: '0.1.0', last_heartbeat_at: new Date().toISOString() }],
      }
      pending.value = false
      return
    }
    try { const result = await scope.api<LicenseStatus>('/v1/licensing'); if (id === request && generation === scope.generation()) { data.value = result; if (result.eligible) { forgetPlan(); preferredPlan.value = null } } }
    catch (e) { if (id === request && generation === scope.generation() && (e as Error).name !== 'AbortError') error.value = consoleError(e) }
    finally { if (id === request) pending.value = false }
  }
  async function command(action: 'checkout' | 'portal' | 'register' | 'disable' | 'rotate', value = '', extra = '') {
    if (!canAdmin.value || pending.value) return
    const generation = scope.generation(); pending.value = true; error.value = ''; notice.value = ''
    try {
      if (action === 'checkout') {
        forgetPlan(); preferredPlan.value = null
        const result = await scope.api<{ url: string }>('/v1/licensing/checkout', { method: 'POST', headers: { 'Idempotency-Key': crypto.randomUUID() }, body: JSON.stringify({ tier: value || 'starter' }) })
        if (generation === scope.generation()) { const url = new URL(result.url); if (url.protocol !== 'https:' || !['checkout.stripe.com', 'billing.stripe.com'].includes(url.hostname)) throw new Error('billing_redirect_invalid'); window.location.assign(url.href) }
      } else if (action === 'portal') {
        const result = await scope.api<{ url: string }>('/v1/licensing/portal', { method: 'POST', headers: { 'Idempotency-Key': crypto.randomUUID() }, body: '{}' })
        if (generation === scope.generation()) { const url = new URL(result.url); if (url.protocol !== 'https:' || !['checkout.stripe.com', 'billing.stripe.com'].includes(url.hostname)) throw new Error('billing_redirect_invalid'); window.location.assign(url.href) }
      } else if (action === 'register') {
        const result = await scope.api<InstanceCredential>('/v1/licensing/deployments', { method: 'POST', body: JSON.stringify({ origin: value, name: extra }) })
        if (generation === scope.generation()) { credential.value = result; notice.value = 'Deployment registered. Copy your Smart License Key (`jq_lic_...`) now — it is shown once.'; await refresh() }
      } else if (action === 'rotate') {
        const result = await scope.api<InstanceCredential>(`/v1/licensing/deployments/${encodeURIComponent(value)}/rotate`, { method: 'POST', body: '{}' })
        if (generation === scope.generation()) { credential.value = result; notice.value = 'Deployment secret rotated and a fresh Smart License Key (`jq_lic_...`) was issued.'; await refresh() }
      } else {
        await scope.api(`/v1/licensing/deployments/${encodeURIComponent(value)}/disable`, { method: 'POST', body: '{}' })
        if (generation === scope.generation()) { credential.value = null; await refresh() }
      }
    } catch (e) { if (generation === scope.generation() && (e as Error).name !== 'AbortError') error.value = consoleError(e) }
    finally { if (generation === scope.generation()) pending.value = false }
  }
  async function copy() {
    if (credential.value) {
      const tokenToCopy = credential.value.license_key || credential.value.client_secret
      await navigator.clipboard.writeText(tokenToCopy)
      notice.value = 'Smart License Key copied. Embed it in /app/config/license.key or set JOOBQUI_LICENSE.'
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
      if (data.value?.eligible) { confirming.value = false; notice.value = 'Your licence is active. Register a deployment to get its licence key.'; return }
      if (Date.now() - started + CHECKOUT_POLL_MS > CHECKOUT_POLL_LIMIT_MS) { confirming.value = false; notice.value = 'Stripe has not confirmed the payment yet. Refresh this page in a few minutes; you were not charged twice.'; return }
      poll = setTimeout(() => { void tick() }, CHECKOUT_POLL_MS)
    }
    await tick()
  }
  watch([scope.organization, scope.identity, scope.demo], () => { ++request; credential.value = null; data.value = null; notice.value = ''; void refresh() })
  onMounted(() => { if (!scope.demo.value && new URLSearchParams(window.location.search).get('checkout') === 'complete') void confirmCheckout(); else void refresh() })
  onScopeDispose(() => { ++request; credential.value = null; clearTimeout(poll) })
  return { scope, data, credential, error, pending, notice, confirming, preferredPlan, canAdmin, refresh, command, copy }
}
