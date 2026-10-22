import { useIntervalFn, useWebSocket } from '@vueuse/core'
import { effectScope, watch, type EffectScope } from 'vue'
import { isRealtimeEvent, type ConnectionStatus, type RealtimeEvent } from '~/types/events'
import type { RealtimeTransport } from './contract'

const PING = 25_000
/** The server closes a socket with this code when the signed-in session ended (signed out or expired). */
const SESSION_ENDED = 1008
/** Failed reconnects between checks that the session is still good. */
const CHECK_EVERY = 3

/**
 * Live feed over a WebSocket (VueUse's useWebSocket does the reconnecting). Reconnects are
 * attempted forever with exponential backoff; each one asks the server to replay events
 * after the last id seen, and a `stream.gap` tells the app to refetch if that was not possible.
 */
export class WsTransport implements RealtimeTransport {
  status: ConnectionStatus = 'closed'
  private scope: EffectScope | null = null
  private lastId: string | null = null
  private attempts = 0
  private readonly handlers = new Set<(event: RealtimeEvent) => void>()
  private readonly statusHandlers = new Set<(status: ConnectionStatus) => void>()

  /**
   * `url` is absolute (ws://… or wss://…) and may already carry a query string. `onSessionEnded` runs when the
   * server closes the socket because the session ended: the transport stops for good, since reconnecting with
   * the same session could only be refused. A handshake the server refuses looks like any failed connection
   * to the browser, so after a few failed attempts `check` is called (the app asks the server who it is; a 401
   * sends the user to sign in).
   */
  constructor(
    private readonly url: () => string,
    private readonly onSessionEnded: () => void = () => {},
    private readonly check: () => void = () => {},
  ) {}

  start(): void {
    if (this.scope) return
    this.setStatus('connecting')
    this.scope = effectScope(true)
    this.scope.run(() => {
      const socket = useWebSocket(() => this.withSince(), {
        autoReconnect: { retries: () => true, delay: () => this.backoff() },
        onConnected: () => {
          this.attempts = 0
          this.setStatus('open')
        },
        onDisconnected: (_ws, event) => {
          if (event.code === SESSION_ENDED) {
            this.stop()
            this.onSessionEnded()
          } else this.setStatus(this.scope ? 'reconnecting' : 'closed')
        },
        onMessage: (_ws, message) => this.receive(message.data),
      })
      // Keeps idle proxies from closing the socket; the server ignores it.
      useIntervalFn(() => socket.status.value === 'OPEN' && socket.send('ping'), PING)
      watch(socket.status, (s) => {
        if (s === 'CONNECTING' && this.attempts > 0) this.setStatus('reconnecting')
      })
    })
  }

  stop(): void {
    this.scope?.stop()
    this.scope = null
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

  private withSince(): string {
    const base = this.url()
    if (!this.lastId) return base
    return `${base}${base.includes('?') ? '&' : '?'}since=${encodeURIComponent(this.lastId)}`
  }

  private backoff(): number {
    this.attempts += 1
    if (this.attempts % CHECK_EVERY === 0) this.check()
    return Math.min(500 * 2 ** (this.attempts - 1), 15_000)
  }

  private receive(raw: unknown): void {
    if (typeof raw !== 'string' || raw === 'pong') return
    let parsed: unknown
    try {
      parsed = JSON.parse(raw)
    } catch {
      return
    }
    if (!isRealtimeEvent(parsed)) return
    this.lastId = parsed.id
    this.handlers.forEach((h) => h(parsed as RealtimeEvent))
  }

  private setStatus(status: ConnectionStatus): void {
    if (this.status === status) return
    this.status = status
    this.statusHandlers.forEach((h) => h(status))
  }
}
