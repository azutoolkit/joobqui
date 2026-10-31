import { useEnvironment } from './useEnvironment'
import { consoleError } from '../utils/errors'
import { operationFixture } from '../utils/operationFixtures'
import type { OperationResource, OperationRow, OperationsPage } from '../types/operations'
export function useOperations(resource: OperationResource) {
  const scope = useEnvironment()
  const data = ref<OperationsPage | null>(null), loading = ref(false), error = ref(''), actionError = ref(''), notice = ref('')
  const offset = ref(0), queue = ref(''), state = ref('waiting'), expanded = ref(''), detail = ref<OperationRow | null>(null)
  const busy = ref(''), submitting = ref(false)
  const cursors = new Map<number, string>([[0, "0"]])
  const redriveKeys = new Map<string, string>()
  let controller: AbortController | undefined, sequence = 0, timer: ReturnType<typeof setInterval> | undefined
  const canOperate = computed(() => !scope.demo.value && ['operator', 'admin'].includes(scope.identity.value?.role ?? ''))
  const selected = computed(() => scope.environments.value.find(e => e.id === scope.environment.value))
  const queues = computed(() => Array.isArray(data.value?.queues) ? data.value!.queues as string[] : [])
  async function refresh() {
    controller?.abort(); controller = new AbortController()
    const request = ++sequence, generation = scope.generation()
    if (!scope.environment.value || !scope.identity.value) { loading.value = false; return }
    loading.value = true; error.value = ''
    try {
      const params = new URLSearchParams({ offset: String(offset.value), state: state.value, queue: queue.value, id: resource === 'workflow-builds' ? cursors.get(offset.value) ?? '0' : '' })
      const result = scope.demo.value ? operationFixture(resource, scope.environment.value) : await scope.api<OperationsPage>(`/v1/environments/${scope.environment.value}/${resource}?${params}`, { signal: controller.signal })
      if (request !== sequence || scope.generation() !== generation) return
      data.value = result
      if (result.next_cursor && result.next_offset !== null) cursors.set(result.next_offset, result.next_cursor)
    } catch (e) { if (request === sequence && scope.generation() === generation && (e as Error).name !== 'AbortError') error.value = consoleError(e) }
    finally { if (request === sequence) loading.value = false }
  }
  function clear() { controller?.abort(); ++sequence; data.value = null; error.value = ''; actionError.value = ''; notice.value = ''; expanded.value = ''; detail.value = null; redriveKeys.clear(); cursors.clear(); cursors.set(0, "0"); offset.value = 0; queue.value = ''; loading.value = false; busy.value = ''; submitting.value = false }
  function chooseEnvironment() {
    if (!scope.environment.value && scope.environments.value[0]) scope.switchEnvironment(scope.environments.value[0].id)
  }
  async function act(row: OperationRow) {
    if (!canOperate.value || busy.value) return
    const generation = scope.generation()
    busy.value = row.id; actionError.value = ''; notice.value = ''
    try {
      if (resource === 'dlq') {
        const operation = `${row.id}:${row.revision}:${row.position}`
        if (!redriveKeys.has(operation)) redriveKeys.set(operation, crypto.randomUUID())
        await scope.api(`/v1/environments/${scope.environment.value}/dlq/${encodeURIComponent(row.id)}/redrive`, { method: 'POST', headers: { 'Idempotency-Key': redriveKeys.get(operation)! }, body: JSON.stringify({ position: row.position, revision: row.revision }) })
      } else await scope.api(`/v1/environments/${scope.environment.value}/${resource}/${encodeURIComponent(row.id)}/${row.status === 'paused' ? 'resume' : 'pause'}`, { method: 'POST', body: '{}' })
      if (generation === scope.generation()) { notice.value = resource === 'dlq' ? `Job ${row.id} returned to its queue.` : `${row.name ?? row.id} ${row.status === 'paused' ? 'resumed' : 'paused'}.`; await refresh() }
    } catch (e) { if (generation === scope.generation() && (e as Error).name !== 'AbortError') actionError.value = consoleError(e) }
    finally { if (generation === scope.generation()) busy.value = '' }
  }
  async function inspect(row: OperationRow) {
    expanded.value = expanded.value === row.id ? '' : row.id; detail.value = null
    if (!expanded.value || resource !== 'workflows' || scope.demo.value) return
    const generation = scope.generation(), id = row.id
    try {
      const result = await scope.api<OperationsPage>(`/v1/environments/${scope.environment.value}/workflows?id=${encodeURIComponent(id)}`)
      if (generation === scope.generation() && expanded.value === id) detail.value = result.items[0] ?? null
    } catch (e) { if (generation === scope.generation() && (e as Error).name !== 'AbortError') actionError.value = consoleError(e) }
  }
  async function enqueue(body: { job_type: string; queue: string; payload: unknown }, key: string) {
    if (!canOperate.value || submitting.value) return false
    const generation = scope.generation()
    submitting.value = true; actionError.value = ''; notice.value = ''
    try {
      const result = await scope.api<{ job_id: string }>(`/v1/environments/${scope.environment.value}/jobs`, { method: 'POST', headers: { 'Idempotency-Key': key }, body: JSON.stringify(body) })
      if (generation === scope.generation()) { notice.value = `Job admitted: ${result.job_id}`; await refresh(); return true }
    } catch (e) { if (generation === scope.generation() && (e as Error).name !== 'AbortError') actionError.value = consoleError(e) }
    finally { if (generation === scope.generation()) submitting.value = false }
    return false
  }
  function page(value: number) { if (resource === 'workflow-builds' && value < offset.value) value = Math.max(0, ...[...cursors.keys()].filter(key => key < offset.value)); offset.value = value; expanded.value = ''; void refresh() }
  function filter(value: { queue: string; state: string }) { queue.value = value.queue; state.value = value.state; offset.value = 0; expanded.value = ''; void refresh() }
  watch([scope.organization, scope.environment, scope.identity, scope.demo], () => { clear(); chooseEnvironment(); void refresh() })
  watch(scope.environments, chooseEnvironment)
  onMounted(() => { chooseEnvironment(); void refresh(); timer = setInterval(() => { if (!loading.value && !busy.value && !document.hidden) void refresh() }, 15000) })
  onScopeDispose(() => { controller?.abort(); ++sequence; clearInterval(timer) })
  return { scope, selected, data, queues, loading, error, actionError, notice, offset, queue, state, expanded, detail, busy, submitting, canOperate, refresh, act, inspect, enqueue, page, filter }
}
