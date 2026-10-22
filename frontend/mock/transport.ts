import type { RealtimeTransport } from '~/services/api/contract'
import type { ConnectionStatus, RealtimeEvent } from '~/types/events'
import type { MockWorld } from './world'

/** Feeds the app the mock world's events, advancing the world's clock as it goes. */
export class MockTransport implements RealtimeTransport {
  status: ConnectionStatus = 'closed'
  private timer: ReturnType<typeof setInterval> | null = null
  private unsubscribe: (() => void) | null = null
  private readonly handlers = new Set<(event: RealtimeEvent) => void>()
  private readonly statusHandlers = new Set<(status: ConnectionStatus) => void>()

  constructor(private readonly world: MockWorld, private readonly intervalMs = 500) {}

  start(): void {
    if (this.timer) return
    this.unsubscribe = this.world.onEvent((event) => this.handlers.forEach((h) => h(event)))
    this.timer = setInterval(() => this.world.tick(Date.now()), this.intervalMs)
    this.setStatus('open')
  }

  stop(): void {
    if (this.timer) clearInterval(this.timer)
    this.timer = null
    this.unsubscribe?.()
    this.unsubscribe = null
    this.setStatus('closed')
  }

  onEvent(handler: (event: RealtimeEvent) => void): () => void {
    this.handlers.add(handler)
    return () => this.handlers.delete(handler)
  }

  onStatus(handler: (status: ConnectionStatus) => void): () => void {
    this.statusHandlers.add(handler)
    return () => this.statusHandlers.delete(handler)
  }

  private setStatus(status: ConnectionStatus): void {
    this.status = status
    this.statusHandlers.forEach((h) => h(status))
  }
}
