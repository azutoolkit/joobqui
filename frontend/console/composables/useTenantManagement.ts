import { useEnvironment } from './useEnvironment'
import { consoleError } from '../utils/errors'
import type { ManagementResource, ManagementData, ManagementAction, Invitation } from '../types/management'
import { managementFixture } from '../utils/managementFixtures'
import { managementRequest } from '../utils/managementRequest'
export function useTenantManagement(resource: ManagementResource) {
  const scope = useEnvironment()
  const invitations = ref<Invitation[]>([])
  const data = ref<ManagementData | null>(null), loading = ref(false), busy = ref(false), error = ref(''), notice = ref(''), secret = ref(''), offset = ref(0)
  const admin = computed(() => scope.identity.value?.role === 'admin' && !scope.identity.value?.environment_id && !scope.demo.value)
  const restricted = computed(() => !!scope.identity.value?.environment_id || resource === 'access' && scope.identity.value?.role !== 'admin' || resource === 'audit' && scope.identity.value?.role === 'viewer')
  let controller: AbortController | undefined, sequence = 0
  async function refresh() {
    controller?.abort(); controller = new AbortController(); const request = ++sequence, generation = scope.generation()
    if (!scope.identity.value || restricted.value) return
    loading.value = true; error.value = ''
    try {
      const params = new URLSearchParams({ offset: String(offset.value) })
      const response = scope.demo.value ? managementFixture(resource, scope.organization.value) : await scope.api<ManagementData>(`/v1/tenant/${resource}?${params}`, { signal: controller.signal })
      if (request === sequence && generation === scope.generation()) data.value = response
      await refreshInvitations(request, generation)
    } catch (e) { if (request === sequence && generation === scope.generation() && (e as Error).name !== 'AbortError') error.value = consoleError(e) }
    finally { if (request === sequence) loading.value = false }
  }
  // The open invitations, on the members page of an admin. A failure leaves the list as it was: the members come first.
  async function refreshInvitations(request: number, generation: number) {
    if (resource !== 'access' || !admin.value) return
    try {
      const response = await scope.api<{ items: Invitation[] }>('/v1/tenant/invitations', { signal: controller?.signal })
      if (request === sequence && generation === scope.generation()) invitations.value = response.items
    } catch { /* shown as no change */ }
  }
  async function revokeInvitation(id: string) {
    if (busy.value || !admin.value) return
    busy.value = true; error.value = ''; notice.value = ''
    try {
      await scope.api(`/v1/tenant/invitations/${encodeURIComponent(id)}`, { method: 'DELETE', body: '{}' })
      notice.value = 'Invitation revoked. Its link no longer works.'
      await refresh()
    } catch (e) { error.value = consoleError(e) }
    finally { busy.value = false }
  }
  async function act(value: ManagementAction) {
    if (busy.value || scope.demo.value || restricted.value || !admin.value) return
    const generation = scope.generation(), request = sequence
    busy.value = true; error.value = ''; notice.value = ''; secret.value = ''
    try {
      const { path, method, body } = managementRequest(resource, value)
      const result = await scope.api<{ token?: string; invited?: boolean }>(path, { method, body: JSON.stringify(body) })
      if (generation !== scope.generation() || request !== sequence) return
      secret.value = result.token ?? ''; notice.value = result.invited ? 'Invitation sent. They join when they accept it; the link works for 7 days.' : 'Changes saved and recorded in the audit log.'
      await refresh()
      if (resource === 'settings' && data.value?.organization) {
        const organization = scope.identity.value?.organizations.find(row => row.id === scope.organization.value)
        if (organization) organization.name = data.value.organization.name
      }
    } catch (e) { if (generation === scope.generation() && request === sequence && (e as Error).name !== 'AbortError') error.value = consoleError(e) }
    finally { if (generation === scope.generation()) busy.value = false }
  }
  function reset() { controller?.abort(); ++sequence; data.value = null; invitations.value = []; secret.value = ''; notice.value = ''; error.value = ''; busy.value = false; loading.value = false; offset.value = 0 }
  function page(value: number) { offset.value = value; secret.value = ''; void refresh() }
  async function copy() { if (secret.value) { try { await navigator.clipboard.writeText(secret.value); notice.value = 'Credential copied. Store it securely; it is shown only once.' } catch { error.value = 'Copy was unavailable. Select the credential and copy it manually.' } } }
  watch([scope.organization, scope.identity, scope.demo], () => { reset(); void refresh() })
  onMounted(() => { void refresh() })
  onScopeDispose(reset)
  return { scope, invitations, revokeInvitation, data, loading, busy, error, notice, secret, offset, admin, restricted, refresh, act, page, copy }
}
