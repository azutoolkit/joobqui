import { useEnvironment } from './useEnvironment'
import { consoleError } from '../utils/errors'
import type { ManagementResource, ManagementData, ManagementAction } from '../types/management'
import { managementFixture } from '../utils/managementFixtures'
export function useTenantManagement(resource: ManagementResource) {
  const scope = useEnvironment()
  const data = ref<ManagementData | null>(null), loading = ref(false), busy = ref(false), error = ref(''), notice = ref(''), secret = ref(''), offset = ref(0)
  const admin = computed(() => scope.identity.value?.role === 'admin' && !scope.identity.value?.environment_id && !scope.demo.value)
  const operator = computed(() => ['admin', 'operator'].includes(scope.identity.value?.role ?? '') && !scope.identity.value?.environment_id && !scope.demo.value)
  const restricted = computed(() => !!scope.identity.value?.environment_id || resource === 'access' && scope.identity.value?.role !== 'admin' || resource === 'audit' && scope.identity.value?.role === 'viewer')
  let controller: AbortController | undefined, sequence = 0
  async function refresh() {
    controller?.abort(); controller = new AbortController(); const request = ++sequence, generation = scope.generation()
    if (!scope.identity.value || restricted.value || resource === 'alerts' && !scope.environment.value) return
    loading.value = true; error.value = ''
    try {
      const params = new URLSearchParams({ offset: String(offset.value), environment: scope.environment.value })
      const response = scope.demo.value ? managementFixture(resource, scope.organization.value) : await scope.api<ManagementData>(`/v1/tenant/${resource}?${params}`, { signal: controller.signal })
      if (request === sequence && generation === scope.generation()) data.value = response
    } catch (e) { if (request === sequence && generation === scope.generation() && (e as Error).name !== 'AbortError') error.value = consoleError(e) }
    finally { if (request === sequence) loading.value = false }
  }
  async function act(value: ManagementAction) {
    if (busy.value || scope.demo.value || restricted.value || !(resource === 'alerts' ? operator.value : admin.value)) return
    const generation = scope.generation(), request = sequence
    busy.value = true; error.value = ''; notice.value = ''; secret.value = ''
    const environment = scope.environment.value
    try {
      let path = `/v1/tenant/${resource}`, method = 'POST'
      const body = { ...value.body }
      if (resource === 'alerts') { path += `/${encodeURIComponent(value.id ?? crypto.randomUUID())}`; method = value.action === 'remove' ? 'DELETE' : 'PUT'; body.environment_id = environment }
      else if (resource === 'security') { path += '/tokens'; if (value.action === 'revoke') path += `/${encodeURIComponent(value.id!)}`; method = value.action === 'revoke' ? 'DELETE' : 'POST' }
      else if (resource === 'access' && value.action === 'remove') { path += `/${encodeURIComponent(value.id!)}`; method = 'DELETE' }
      else if (resource === 'settings') { method = 'PATCH'; if (value.action === 'environment') path += `/environments/${encodeURIComponent(value.id!)}` }
      const result = await scope.api<{ token?: string }>(path, { method, body: JSON.stringify(body) })
      if (generation !== scope.generation() || request !== sequence) return
      secret.value = result.token ?? ''; notice.value = 'Changes saved and recorded in the audit log.'
      await refresh()
      if (resource === 'settings' && data.value) {
        const organization = scope.identity.value?.organizations.find(row => row.id === scope.organization.value)
        if (organization && data.value.organization) organization.name = data.value.organization.name
        for (const updated of data.value.environments ?? []) {
          const known = scope.environments.value.find(row => row.id === updated.id)
          if (known) { known.name = updated.name; known.status = updated.status as typeof known.status }
        }
      }
    } catch (e) { if (generation === scope.generation() && request === sequence && (e as Error).name !== 'AbortError') error.value = consoleError(e) }
    finally { if (generation === scope.generation()) busy.value = false }
  }
  function reset() { controller?.abort(); ++sequence; data.value = null; secret.value = ''; notice.value = ''; error.value = ''; busy.value = false; loading.value = false; offset.value = 0 }
  function page(value: number) { offset.value = value; secret.value = ''; void refresh() }
  async function copy() { if (secret.value) { try { await navigator.clipboard.writeText(secret.value); notice.value = 'Credential copied. Store it securely; it is shown only once.' } catch { error.value = 'Copy was unavailable. Select the credential and copy it manually.' } } }
  watch([scope.organization, scope.environment, scope.identity, scope.demo], () => { reset(); void refresh() })
  watch(scope.environments, () => { if (resource === 'alerts' && !scope.environment.value && scope.environments.value[0]) scope.switchEnvironment(scope.environments.value[0].id) })
  onMounted(() => { if (resource === 'alerts' && !scope.environment.value && scope.environments.value[0]) scope.switchEnvironment(scope.environments.value[0].id); void refresh() })
  onScopeDispose(reset)
  return { scope, data, loading, busy, error, notice, secret, offset, admin, operator, restricted, refresh, act, page, copy }
}
