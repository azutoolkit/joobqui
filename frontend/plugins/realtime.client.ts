import { getApi } from '~/services/api/registry'
import { connectRealtime } from '~/services/realtime'

/** Connects the live feed once the app is up, and keeps worker "last seen" ages ticking. */
export default defineNuxtPlugin({
  name: 'realtime',
  setup(nuxtApp) {
    // Start after hydration: connection state differs from the server-rendered markup.
    nuxtApp.hook('app:mounted', () => {
      const api = getApi()
      const ui = useUiStore()
      ui.mode = api.mode
      const readCapabilities = () => void api.capabilities().then((c) => (ui.capabilities = c)).catch(() => {})
      readCapabilities()

      const disconnect = connectRealtime(api, {
        ui,
        telemetry: useTelemetryStore(),
        queues: useQueueStore(),
        workers: useWorkerStore(),
        workflows: useWorkflowStore(),
      })
      let ticks = 0
      const clock = setInterval(() => {
        useWorkerStore().tickClock()
        // Counters are folded from events and drift a little; resync them now and then.
        if (++ticks % 15 === 0 && useQueueStore().loaded) void useQueueStore().load()
        // The flags follow the server's settings (a restart with retention or an archive turned on or off): read them again every 5 minutes.
        if (ticks % 300 === 0) readCapabilities()
      }, 1000)
      const stop = () => {
        clearInterval(clock)
        disconnect()
      }
      window.addEventListener('pagehide', stop)
      if (import.meta.hot) import.meta.hot.dispose(stop)
    })
  },
})
