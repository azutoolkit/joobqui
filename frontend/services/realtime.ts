import type { JoobqApi } from '~/services/api/contract'
import type { RealtimeEvent } from '~/types/events'
import { EventBuffer } from '~/utils/event-buffer'
import type { useQueueStore } from '~/stores/useQueueStore'
import type { useTelemetryStore } from '~/stores/useTelemetryStore'
import type { useUiStore } from '~/stores/useUiStore'
import type { useWorkerStore } from '~/stores/useWorkerStore'
import type { useWorkflowStore } from '~/stores/useWorkflowStore'

export interface RealtimeStores {
  ui: ReturnType<typeof useUiStore>
  telemetry: ReturnType<typeof useTelemetryStore>
  queues: ReturnType<typeof useQueueStore>
  workers: ReturnType<typeof useWorkerStore>
  workflows: ReturnType<typeof useWorkflowStore>
}

/**
 * Feeds the live stream into the stores. Events are batched (one render pass per burst);
 * a `stream.gap` means events were lost, so everything already loaded is fetched again.
 * Returns a function that disconnects.
 */
export function connectRealtime(api: JoobqApi, stores: RealtimeStores, batchMs = 100): () => void {
  const transport = api.stream()

  const route = (event: RealtimeEvent): void => {
    switch (event.type) {
      case 'metrics.tick':
        return stores.telemetry.applyTick(event.data)
      case 'worker.heartbeat':
        return stores.workers.heartbeat(event.data)
      case 'worker.left':
        return stores.workers.left(event.data.id)
      case 'stream.gap':
        return void refetch(stores)
      default:
        stores.queues.applyEvent(event)
        stores.workflows.applyEvent(event)
    }
  }

  const buffer = new EventBuffer<RealtimeEvent>((batch) => {
    // One bad event must not cost the rest of its batch.
    for (const event of batch) {
      try {
        route(event)
      } catch (error) {
        console.error('[realtime] could not apply', event.type, error)
      }
    }
    stores.ui.noteEvent(batch[batch.length - 1]!.ts)
  }, batchMs)

  const offEvent = transport.onEvent((event) => buffer.push(event))
  const offStatus = transport.onStatus((status) => (stores.ui.connection = status))
  stores.ui.connection = transport.status
  transport.start()

  return () => {
    offEvent()
    offStatus()
    buffer.dispose()
    transport.stop()
  }
}

function refetch(stores: RealtimeStores): void {
  if (stores.queues.loaded) void stores.queues.load()
  if (stores.workers.loaded) void stores.workers.load()
  if (stores.telemetry.loaded) void stores.telemetry.load()
  stores.workflows.listStale = true
  if (stores.workflows.current) void stores.workflows.open(stores.workflows.current.id, true)
}
