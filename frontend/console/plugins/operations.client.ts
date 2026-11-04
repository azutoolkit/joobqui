import { createLiveDriver } from '~/services/api/liveDriver'
import { setApi } from '~/services/api/registry'
import { WsTransport } from '~/services/api/wsTransport'
import { connectRealtime } from '~/services/realtime'
import { useEnvironment } from '../composables/useEnvironment'
import { operationsHttp, operationsDownload, type OperationsScope } from '../utils/operationsClient'

export default defineNuxtPlugin((app) => {
  const scope = useEnvironment()
  const ready = useState('operations:ready', () => false)
  const error = useState('operations:error', () => '')
  const retry = useState('operations:retry', () => 0)
  let controller = new AbortController(), disconnect = () => {}, clock: ReturnType<typeof setInterval> | undefined
  const current = (): OperationsScope => ({ organization: scope.organization.value, environment: scope.environment.value, generation: scope.generation(), selfHosted: scope.selfHosted.value })
  watch([scope.organization, scope.environment, scope.environments, scope.identity, scope.demo, scope.selfHosted, retry], async () => {
    ready.value = false; error.value = ''; controller.abort(); disconnect(); if (clock) clearInterval(clock)
    controller = new AbortController()
    const selection = current(), signal = controller.signal
    // Dispose old state before mounting the new environment. In-flight actions
    // retain their old driver and cannot update the newly created stores.
    const pinia = app.$pinia as ReturnType<typeof usePinia> & { _s: Map<string, { $dispose(): void }> }
    for (const [id, store] of pinia._s) { store.$dispose(); delete pinia.state.value[id] }
    const selected = scope.environments.value.find(item => item.id === selection.environment)
    if (!scope.identity.value || !selection.environment || (!scope.demo.value && !scope.selfHosted.value && !selected?.observation?.reasons?.includes('private_operations_service'))) return
    try {
      const api = scope.demo.value
        ? (await import('~/services/api/mockDriver')).createMockDriver({ failureRate: 0, role: scope.identity.value.role })
        : createLiveDriver(operationsHttp(selection, current, signal), () => new WsTransport(
          () => location.origin.replace(/^http/, 'ws') + operationsDownload(selection, '/api/v1/stream'),
          () => { void scope.initialize(false) },
          () => { void scope.api(scope.selfHosted.value ? '/api/v1/session' : '/v1/console/session').catch(() => {}) },
        ))
      if (signal.aborted) return
      setApi(api)
      const ui = useUiStore(pinia)
      ui.role = scope.identity.value.role; ui.mode = api.mode
      ui.capabilities = await api.capabilities()
      if (signal.aborted) return
      disconnect = connectRealtime(api, { ui, telemetry: useTelemetryStore(pinia), queues: useQueueStore(pinia), workers: useWorkerStore(pinia), workflows: useWorkflowStore(pinia) })
      clock = setInterval(() => useWorkerStore(pinia).tickClock(), 1000)
      ready.value = true
    } catch (failure) {
      if (!signal.aborted) error.value = (failure as Error).message === 'operations_service_not_configured'
        ? 'This environment needs a private operations service. Ask your deployment administrator to connect it.'
        : `Could not load environment controls: ${(failure as Error).message}`
    }
  }, { immediate: true, flush: 'sync' })
  const stop = () => { controller.abort(); disconnect(); if (clock) clearInterval(clock) }
  window.addEventListener('pagehide', stop)
  if (import.meta.hot) import.meta.hot.dispose(stop)
})
