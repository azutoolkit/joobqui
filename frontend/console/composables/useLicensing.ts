import { useEnvironment } from './useEnvironment'
import { consoleError } from '../utils/errors'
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
}
export interface InstanceCredential {
  deployment_id: string
  organization_id: string
  client_secret: string
  callback_uri: string
  license_key?: string
}
export function useLicensing() {
  const scope = useEnvironment(), data = ref<LicenseStatus | null>(null), credential = ref<InstanceCredential | null>(null)
  const error = ref(''), pending = ref(false), notice = ref('')
  let request = 0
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
    try { const result = await scope.api<LicenseStatus>('/v1/licensing'); if (id === request && generation === scope.generation()) data.value = result }
    catch (e) { if (id === request && generation === scope.generation() && (e as Error).name !== 'AbortError') error.value = consoleError(e) }
    finally { if (id === request) pending.value = false }
  }
  async function command(action: 'checkout' | 'portal' | 'register' | 'disable' | 'rotate', value = '', extra = '') {
    if (!canAdmin.value || pending.value) return
    const generation = scope.generation(); pending.value = true; error.value = ''; notice.value = ''
    try {
      if (action === 'checkout') {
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
  watch([scope.organization, scope.identity, scope.demo], () => { ++request; credential.value = null; data.value = null; notice.value = ''; void refresh() })
  onMounted(refresh)
  onScopeDispose(() => { ++request; credential.value = null })
  return { scope, data, credential, error, pending, notice, canAdmin, refresh, command, copy }
}
