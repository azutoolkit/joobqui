import { useEnvironment } from './useEnvironment'
import { useJsonClipboard } from './useJsonClipboard'
import { demoWorkflows } from '../utils/fixtures'
import { workflowGraph, workflowObservationStale } from '../utils/workflowGraph'
import { consoleError } from '../utils/errors'
import type { Workflow } from '../types/console'
import type { OperationRow, OperationsPage } from '../types/operations'
interface PublishedWorkflow extends Workflow { publication_status: 'current' | 'stale' | 'unpublished'; observed_at: string; seq: string; definition_hash: string }
export function useWorkflows() {
  const scope = useEnvironment(), { demo, organization, environment } = scope, clipboard = useJsonClipboard()
  const selected = ref<string | null>(null), selectedNode = ref<string | null>(null), view = ref<'executions' | 'graph'>(demo.value ? 'graph' : 'executions')
  const runs = ref<OperationRow[]>([]), live = ref<PublishedWorkflow | null>(null), loading = ref(false), error = ref(''), observedAt = ref(''), publication = ref('unpublished')
  const history = ref<unknown[]>([]), historyTotal = ref(0), historyOffset = ref(0), historyLoading = ref(false), historyError = ref(''), listNext = ref<number | null>(null), listOffset = ref(0), clock = ref(Date.now())
  let controller: AbortController | undefined, historyController: AbortController | undefined, sequence = 0, historySequence = 0, timer: ReturnType<typeof setInterval> | undefined, disposed = false
  const scopeKey = computed(() => `${organization.value}:${environment.value}:${demo.value}`)
  const demoDefinitions = computed(() => demoWorkflows.map(workflow => ({ ...workflow, id: `${organization.value}:${environment.value || 'fleet'}:${workflow.id}` })))
  const workflows = computed(() => demo.value ? demoDefinitions.value : runs.value)
  const workflow = computed<Workflow | null>(() => demo.value ? demoDefinitions.value.find(item => item.id === selected.value) ?? demoDefinitions.value[0] ?? null : live.value)
  const graph = computed(() => workflowGraph(workflow.value))
  const stale = computed(() => !demo.value && workflowObservationStale(publication.value, observedAt.value, clock.value, !!error.value))
  function clear() {
    ++sequence; ++historySequence; controller?.abort(); historyController?.abort()
    selected.value = null; selectedNode.value = null; live.value = null; runs.value = []; loading.value = false; error.value = ''; observedAt.value = ''; publication.value = 'unpublished'; history.value = []; historyTotal.value = 0; historyOffset.value = 0; listOffset.value = 0; listNext.value = null; historyLoading.value = false; historyError.value = ''; clipboard.reset()
  }
  async function refreshHistory(offset = historyOffset.value) {
    if (demo.value || !selected.value || disposed) return
    historyController?.abort(); historyController = new AbortController()
    const request = ++historySequence, generation = scope.generation(), id = selected.value
    historyLoading.value = true; historyError.value = ''
    try {
      const result = await scope.api<OperationsPage>(`/v1/environments/${environment.value}/workflows?id=${encodeURIComponent(id)}&offset=${offset}`, { signal: AbortSignal.any([historyController.signal, AbortSignal.timeout(10000)]) })
      if (request !== historySequence || generation !== scope.generation() || id !== selected.value || disposed) return
      const row = result.items[0]
      history.value = Array.isArray(row?.history) ? row.history : []; historyTotal.value = Number(row?.history_total ?? 0); historyOffset.value = offset
    } catch (e) { if (request === historySequence && generation === scope.generation() && !disposed && (e as Error).name !== 'AbortError') historyError.value = consoleError(e) }
    finally { if (request === historySequence && !disposed) historyLoading.value = false }
  }
  async function refresh() {
    if (demo.value || !environment.value || !scope.identity.value || disposed) return
    controller?.abort(); controller = new AbortController()
    const request = ++sequence, generation = scope.generation(), id = selected.value
    loading.value = true
    const signal = AbortSignal.any([controller.signal, AbortSignal.timeout(10000)])
    try {
      const listing = await scope.api<OperationsPage>(`/v1/environments/${environment.value}/workflows?offset=${listOffset.value}`, { signal })
      if (request !== sequence || generation !== scope.generation() || disposed) return
      runs.value = listing.items; listNext.value = listing.next_offset
      const target = id ?? listing.items[0]?.id
      if (!target) { live.value = null; publication.value = 'unpublished'; error.value = ''; return }
      if (!selected.value) selected.value = target
      const result = await scope.api<OperationsPage>(`/v1/environments/${environment.value}/workflow-graph?id=${encodeURIComponent(target)}`, { signal })
      if (request !== sequence || generation !== scope.generation() || selected.value !== target || disposed) return
      const row = result.items[0] as unknown as PublishedWorkflow | undefined
      error.value = ''; publication.value = row?.publication_status ?? 'unpublished'
      live.value = row?.nodes ? row : null; observedAt.value = row?.observed_at ?? ''; clock.value = Date.now()
      await refreshHistory()
    } catch (e) { if (request === sequence && generation === scope.generation() && !disposed && (e as Error).name !== 'AbortError') error.value = consoleError(e) }
    finally { if (request === sequence && !disposed) loading.value = false }
  }
  function choose(id: string) { if (selected.value === id) return; ++sequence; ++historySequence; controller?.abort(); historyController?.abort(); selected.value = id; selectedNode.value = null; live.value = null; history.value = []; historyOffset.value = 0; historyLoading.value = false; observedAt.value = ''; error.value = ''; historyError.value = ''; clipboard.reset(); void refresh() }
  function pageRuns(offset: number) { listOffset.value = offset; selected.value = null; selectedNode.value = null; live.value = null; history.value = []; historyOffset.value = 0; historyLoading.value = false; historyError.value = ''; observedAt.value = ''; clipboard.reset(); void refresh() }
  function inspect(id: string) { if (workflow.value?.nodes.some(node => node.id === id)) selectedNode.value = id }
  watch([organization, environment, scope.identity, demo], () => { clear(); if (view.value === 'graph') void refresh() })
  watch(demo, value => { view.value = value ? 'graph' : 'executions' })
  watch(view, value => { if (value === 'graph') { if (!environment.value && scope.environments.value[0]) scope.switchEnvironment(scope.environments.value[0].id); void refresh() } else { ++sequence; ++historySequence; controller?.abort(); historyController?.abort(); loading.value = false; historyLoading.value = false } })
  watch(selectedNode, clipboard.reset)
  watch([live, history], () => { clipboard.reset(); if (selectedNode.value && !workflow.value?.nodes.some(node => node.id === selectedNode.value)) selectedNode.value = null })
  onMounted(() => { if (view.value === 'graph') void refresh(); timer = setInterval(() => { clock.value = Date.now(); if (view.value === 'graph' && !loading.value && !historyLoading.value && !document.hidden) void refresh() }, 15000) })
  onScopeDispose(() => { disposed = true; clear(); clearInterval(timer) })
  return { workflows, workflow, graph, selected, selectedNode, scopeKey, view, inspect, clipboard, demo, runs, loading, error, observedAt, stale, publication, refresh, choose, history, historyTotal, historyOffset, historyLoading, historyError, refreshHistory, listNext, listOffset, pageRuns }
}
