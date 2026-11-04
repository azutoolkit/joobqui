import { useEnvironment } from './useEnvironment'
import { consoleError } from '../utils/errors'
export interface LicensedDeployment { id: string; origin: string; disabled: boolean }
export interface LicenseStatus { eligible: boolean; status: string; deployments: LicensedDeployment[] }
export interface InstanceCredential { deployment_id: string; organization_id: string; client_secret: string; callback_uri: string }
export function useLicensing() {
  const scope = useEnvironment(), data = ref<LicenseStatus | null>(null), credential = ref<InstanceCredential | null>(null)
  const error = ref(''), pending = ref(false), notice = ref('')
  let request = 0
  const canAdmin = computed(() => scope.identity.value?.role === 'admin' && !scope.identity.value.environment_id && !scope.demo.value)
  async function refresh() {
    const id = ++request, generation = scope.generation(); error.value = ''; pending.value = true
    if (scope.demo.value) { pending.value = false; return }
    if (scope.selfHosted.value) {
      try {
        await scope.api<{ configured: boolean; issuer: string }>('/api/v1/license')
        if (id === request && generation === scope.generation()) {
          data.value = { eligible: true, status: 'active', deployments: [{ id: 'self-hosted', origin: window.location.origin, disabled: false }] }
        }
      } catch (e) { if (id === request && generation === scope.generation() && (e as Error).name !== 'AbortError') error.value = consoleError(e) }
      finally { if (id === request) pending.value = false }
      return
    }
    try { const result = await scope.api<LicenseStatus>('/v1/licensing'); if (id === request && generation === scope.generation()) data.value = result }
    catch (e) { if (id === request && generation === scope.generation() && (e as Error).name !== 'AbortError') error.value = consoleError(e) }
    finally { if (id === request) pending.value = false }
  }
  async function command(action: 'checkout' | 'portal' | 'register' | 'disable', value = '') {
    if (!canAdmin.value || pending.value) return
    const generation = scope.generation(); pending.value = true; error.value = ''; notice.value = ''
    try {
      if (action === 'checkout' || action === 'portal') {
        const result = await scope.api<{ url: string }>(`/v1/licensing/${action}`, { method: 'POST', headers: { 'Idempotency-Key': crypto.randomUUID() }, body: '{}' })
        if (generation === scope.generation()) { const url = new URL(result.url); if (url.protocol !== 'https:' || !['checkout.stripe.com', 'billing.stripe.com'].includes(url.hostname)) throw new Error('billing_redirect_invalid'); window.location.assign(url.href) }
      } else if (action === 'register') {
        const result = await scope.api<InstanceCredential>('/v1/licensing/deployments', { method: 'POST', body: JSON.stringify({ origin: value }) })
        if (generation === scope.generation()) { credential.value = result; notice.value = 'Deployment registered. Save its private credential now; it is shown only once.'; await refresh() }
      } else {
        await scope.api(`/v1/licensing/deployments/${encodeURIComponent(value)}/disable`, { method: 'POST', body: '{}' })
        if (generation === scope.generation()) { credential.value = null; await refresh() }
      }
    } catch (e) { if (generation === scope.generation() && (e as Error).name !== 'AbortError') error.value = consoleError(e) }
    finally { if (generation === scope.generation()) pending.value = false }
  }
  async function copy() { if (credential.value) { await navigator.clipboard.writeText(credential.value.client_secret); notice.value = 'Private credential copied. Store it in your deployment secret file.' } }
  watch([scope.organization, scope.identity, scope.demo], () => { ++request; credential.value = null; data.value = null; notice.value = ''; void refresh() })
  onMounted(refresh)
  onScopeDispose(() => { ++request; credential.value = null })
  return { scope, data, credential, error, pending, notice, canAdmin, refresh, command, copy }
}
