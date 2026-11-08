import { createLiveDriver } from '~/services/api/liveDriver'
import { createHttp, type Http } from '~/services/api/http'
import { setApi } from '~/services/api/registry'
import { WsTransport } from '~/services/api/wsTransport'
import { connectRealtime } from '~/services/realtime'
import { useEnvironment } from '../composables/useEnvironment'

/** Requests of one session only: once the scope changes (sign-out, another sign-in) the old driver's calls are refused. */
function scopedHttp(signal: AbortSignal): Http {
  const http = createHttp('')
  return async <T>(...args: Parameters<Http>): Promise<T> => {
    if (signal.aborted) throw new DOMException('Scope changed', 'AbortError')
    const result = await http<T>(...args)
    if (signal.aborted) throw new DOMException('Scope changed', 'AbortError')
    return result
  }
}

// The control-plane build serves operations only for a self-hosted server (the console falls back to it when
// /v1/console/session is absent); the SaaS portal has no environments to operate.
export default defineNuxtPlugin((app) => {
  const scope = useEnvironment()
  const ready = useState('operations:ready', () => false)
  const error = useState('operations:error', () => '')
  const retry = useState('operations:retry', () => 0)
  let controller = new AbortController(), disconnect = () => {}, clock: ReturnType<typeof setInterval> | undefined
  watch([scope.organization, scope.environment, scope.environments, scope.identity, scope.demo, scope.selfHosted, retry], async () => {
    ready.value = false; error.value = ''; controller.abort(); disconnect(); if (clock) clearInterval(clock)
    controller = new AbortController()
    const signal = controller.signal
    // Dispose old state before mounting the new session. In-flight actions
    // retain their old driver and cannot update the newly created stores.
    const pinia = app.$pinia as ReturnType<typeof usePinia> & { _s: Map<string, { $dispose(): void }> }
    for (const [id, store] of pinia._s) { store.$dispose(); delete pinia.state.value[id] }
    if (!scope.identity.value || !scope.selfHosted.value || !scope.environment.value) return
    try {
      const api = createLiveDriver(scopedHttp(signal), () => new WsTransport(
        () => location.origin.replace(/^http/, 'ws') + '/api/v1/stream',
        () => { void scope.initialize(false) },
        () => { void scope.api('/api/v1/session').catch(() => {}) },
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
      if (!signal.aborted) error.value = `Could not load the server's controls: ${(failure as Error).message}`
    }
  }, { immediate: true, flush: 'sync' })
  const stop = () => { controller.abort(); disconnect(); if (clock) clearInterval(clock) }
  window.addEventListener('pagehide', stop)
  if (import.meta.hot) import.meta.hot.dispose(stop)
})
