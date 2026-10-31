import { useEnvironment } from './useEnvironment'
import { useJsonClipboard } from './useJsonClipboard'
import { consoleError } from '../utils/errors'
import { operationFixture } from '../utils/operationFixtures'
import { operationIdentity, optimisticOperation, operationIsUnconfirmed, type OperationIntent } from '../utils/operationState'
import type { OperationResource, OperationRow, OperationsPage } from '../types/operations'
export function useOperations(resource: OperationResource) {
  const scope = useEnvironment(), route = useRoute(), clipboard = useJsonClipboard()
  const data = ref<OperationsPage | null>(null), loading = ref(false), error = ref(''), actionError = ref(''), notice = ref('')
  const offset = ref(0), queue = ref(''), state = ref('waiting'), search = ref(''), expanded = ref(''), detail = ref<OperationRow | null>(null), detailLoading = ref(false), detailError = ref('')
  const busy = ref(''), pendingAction = ref(''), submitting = ref(false), selectedKey = ref(''), uncertain = shallowRef<OperationIntent | null>(null)
  const cursors = new Map<number, string>([[0, '0']]), redriveKeys = new Map<string, string>()
  let controller: AbortController | undefined, actionController: AbortController | undefined, detailController: AbortController | undefined
  let sequence = 0, operation = 0, detailSequence = 0, timer: ReturnType<typeof setInterval> | undefined, disposed = false
  const canOperate = computed(() => !scope.demo.value && ['operator', 'admin'].includes(scope.identity.value?.role ?? ''))
  const selected = computed(() => scope.environments.value.find(e => e.id === scope.environment.value))
  const selectedRow = computed(() => data.value?.items.find(row => operationIdentity(row) === selectedKey.value) ?? null)
  const queues = computed(() => Array.isArray(data.value?.queues) ? data.value!.queues as string[] : [])
  const rows = computed(() => { const q = search.value.trim().toLowerCase(); return (data.value?.items ?? []).filter(row => !q || [row.id, row.name, row.queue, row.status, row.host].some(value => String(value ?? '').toLowerCase().includes(q))) })
  async function refresh() {
    if (busy.value || disposed) return
    controller?.abort(); controller = new AbortController()
    const request = ++sequence, generation = scope.generation()
    if (!scope.environment.value || !scope.identity.value) { loading.value = false; return }
    loading.value = true; error.value = ''
    try {
      const params = new URLSearchParams({ offset: String(offset.value), state: state.value, queue: queue.value, id: resource === 'workflow-builds' ? cursors.get(offset.value) ?? '0' : '' })
      const result = scope.demo.value ? operationFixture(resource, scope.environment.value) : await scope.api<OperationsPage>(`/v1/environments/${scope.environment.value}/${resource}?${params}`, { signal: controller.signal })
      if (request !== sequence || scope.generation() !== generation || disposed) return
      data.value = result
      if (result.next_cursor && result.next_offset !== null) cursors.set(result.next_offset, result.next_cursor)
      if (uncertain.value && uncertain.value.kind !== 'redrive') { uncertain.value = null; actionError.value = ''; notice.value = 'Current Redis state refreshed. The earlier request outcome was not confirmed.' }
    } catch (e) { if (request === sequence && scope.generation() === generation && !disposed && (e as Error).name !== 'AbortError') error.value = consoleError(e) }
    finally { if (request === sequence && !disposed) loading.value = false }
  }
  function clear() {
    ++operation; ++detailSequence; ++sequence
    controller?.abort(); actionController?.abort(); detailController?.abort()
    data.value = null; error.value = ''; actionError.value = ''; notice.value = ''; expanded.value = ''; detail.value = null; detailError.value = ''; detailLoading.value = false
    redriveKeys.clear(); cursors.clear(); cursors.set(0, '0'); offset.value = 0; queue.value = ''; search.value = ''; selectedKey.value = ''; loading.value = false; busy.value = ''; pendingAction.value = ''; submitting.value = false; uncertain.value = null; clipboard.reset()
  }
  function chooseEnvironment() { if (!scope.environment.value && scope.environments.value[0]) scope.switchEnvironment(scope.environments.value[0].id) }
  async function run(intent: OperationIntent) {
    if (!canOperate.value || busy.value || loading.value || disposed || intent.generation !== scope.generation()) return
    const request = ++operation, generation = scope.generation(), before = data.value
    controller?.abort(); ++sequence; loading.value = false
    actionController?.abort(); actionController = new AbortController()
    busy.value = intent.row.id; pendingAction.value = intent.kind === 'redrive' ? 'Redriving' : intent.kind === 'pause' ? 'Pausing' : 'Resuming'; actionError.value = ''; notice.value = ''; uncertain.value = null
    if (before) data.value = optimisticOperation(before, intent)
    if (intent.kind === 'redrive' && expanded.value === intent.row.id) expanded.value = ''
    try {
      const signal = AbortSignal.any([actionController.signal, AbortSignal.timeout(15000)])
      const prefix = `/v1/environments/${scope.environment.value}`
      if (intent.kind === 'redrive') await scope.api(`${prefix}/dlq/${encodeURIComponent(intent.row.id)}/redrive`, { method: 'POST', signal, headers: { 'Idempotency-Key': intent.key! }, body: JSON.stringify({ position: intent.row.position, revision: intent.row.revision }) })
      else await scope.api(`${prefix}/${resource}/${encodeURIComponent(intent.row.id)}/${intent.kind}`, { method: 'POST', signal, body: '{}' })
      if (request !== operation || generation !== scope.generation() || disposed) return
      notice.value = intent.kind === 'redrive' ? `Job ${intent.row.id} returned to its queue.` : `${intent.row.name ?? intent.row.id} ${intent.kind === 'pause' ? 'paused' : 'resumed'}.`
      busy.value = ''; pendingAction.value = ''
      await refresh()
    } catch (e) {
      if (request !== operation || generation !== scope.generation() || disposed) return
      data.value = before
      actionError.value = consoleError(e)
      if (operationIsUnconfirmed(e)) uncertain.value = intent
    } finally { if (request === operation && generation === scope.generation() && !disposed) { busy.value = ''; pendingAction.value = '' } }
  }
  async function act(row: OperationRow) {
    if (!canOperate.value || busy.value || loading.value || uncertain.value) return
    const current = data.value?.items.find(item => operationIdentity(item) === operationIdentity(row))
    if (!current || !['queues', 'schedules', 'dlq'].includes(resource) || resource === 'schedules' && !data.value?.schedule_controls) return
    const intent: OperationIntent = { kind: resource === 'dlq' ? 'redrive' : row.status === 'paused' ? 'resume' : 'pause', row: { ...current }, generation: scope.generation() }
    if (intent.kind === 'redrive') {
      const id = operationIdentity(current)
      if (!redriveKeys.has(id)) redriveKeys.set(id, crypto.randomUUID())
      intent.key = redriveKeys.get(id)!
    }
    await run(intent)
  }
  async function retry() { if (uncertain.value) await run(uncertain.value) }
  async function inspect(row: OperationRow) {
    ++detailSequence; detailController?.abort(); clipboard.reset()
    expanded.value = expanded.value === row.id ? '' : row.id; detail.value = null; detailError.value = ''; detailLoading.value = false
    if (!expanded.value || resource !== 'workflows' || scope.demo.value) return
    const generation = scope.generation(), id = row.id, request = detailSequence
    detailController = new AbortController(); detailLoading.value = true
    try {
      const result = await scope.api<OperationsPage>(`/v1/environments/${scope.environment.value}/workflows?id=${encodeURIComponent(id)}`, { signal: detailController.signal })
      if (generation === scope.generation() && expanded.value === id && request === detailSequence && !disposed) detail.value = result.items[0] ?? null
    } catch (e) { if (generation === scope.generation() && request === detailSequence && !disposed && (e as Error).name !== 'AbortError') detailError.value = consoleError(e) }
    finally { if (request === detailSequence && !disposed) detailLoading.value = false }
  }
  async function enqueue(body: { job_type: string; queue: string; payload: unknown }, key: string) {
    if (!canOperate.value || submitting.value || uncertain.value) return false
    const generation = scope.generation(), request = operation
    submitting.value = true; actionError.value = ''; notice.value = ''
    try {
      const result = await scope.api<{ job_id: string }>(`/v1/environments/${scope.environment.value}/jobs`, { method: 'POST', headers: { 'Idempotency-Key': key }, body: JSON.stringify(body) })
      if (generation === scope.generation() && request === operation && !disposed) { notice.value = `Job admitted: ${result.job_id}`; await refresh(); return true }
    } catch (e) { if (generation === scope.generation() && request === operation && !disposed && (e as Error).name !== 'AbortError') actionError.value = consoleError(e) }
    finally { if (generation === scope.generation() && request === operation && !disposed) submitting.value = false }
    return false
  }
  function page(value: number) { if (busy.value) return; if (resource === 'workflow-builds' && value < offset.value) value = Math.max(0, ...[...cursors.keys()].filter(key => key < offset.value)); offset.value = value; expanded.value = ''; selectedKey.value = ''; void refresh() }
  function filter(value: { queue: string; state: string }) { if (busy.value) return; queue.value = value.queue; state.value = value.state; offset.value = 0; expanded.value = ''; selectedKey.value = ''; void refresh() }
  function select(row: OperationRow) { selectedKey.value = operationIdentity(row) }
  function find(value: string) { search.value = value.slice(0, 200); selectedKey.value = ''; expanded.value = ''; detail.value = null }
  const routeQuery = () => typeof route.query.q === 'string' ? route.query.q.slice(0, 200) : ''
  watch(() => route.query.q, () => find(routeQuery()))
  watch([scope.organization, scope.environment, scope.identity, scope.demo], () => { clear(); chooseEnvironment(); void refresh() })
  watch(scope.environments, chooseEnvironment)
  watch([data, expanded, detail], clipboard.reset)
  onMounted(async () => { chooseEnvironment(); await nextTick(); if (disposed) return; find(routeQuery()); void refresh(); timer = setInterval(() => { if (!loading.value && !busy.value && !uncertain.value && !document.hidden) void refresh() }, 15000) })
  onScopeDispose(() => { disposed = true; clear(); clearInterval(timer) })
  return { scope, selected, selectedRow, data, rows, queues, loading, error, actionError, notice, offset, queue, state, search, expanded, detail, detailLoading, detailError, busy, pendingAction, uncertain, submitting, canOperate, clipboard, refresh, act, retry, inspect, enqueue, page, filter, select, find }
}
