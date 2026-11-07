import type { HistoryEvent, WorkflowStatus } from './workflow'
import type { MetricsTick } from './telemetry'
import type { WorkerNode } from './worker'

/** Wire envelope of every realtime message. */
export interface Envelope<T extends string, D> {
  v: 1
  id: string
  ts: number
  type: T
  data: D
}

export type JobEventType = 'job.enqueued' | 'job.started' | 'job.completed' | 'job.failed' | 'job.retrying' | 'job.dead'

export interface JobEventData {
  jid: string
  queue: string
  worker_id?: string
  error?: string
  delay_ms?: number
}

/** Spreads a union of type names into one envelope each, so `Extract<RealtimeEvent, {type: T}>` works. */
type Each<T extends string, D> = T extends string ? Envelope<T, D> : never

export type RealtimeEvent =
  | Each<JobEventType, JobEventData>
  | Each<'queue.paused' | 'queue.resumed', { queue: string }>
  | Envelope<'queue.resized', { queue: string; concurrency: number }>
  | Envelope<'queue.throttled', { queue: string; limit: number; period_ms: number }>
  | Envelope<'queue.unthrottled', { queue: string }>
  | Envelope<'worker.heartbeat', WorkerNode>
  | Envelope<'worker.left', { id: string }>
  | Envelope<'workflow.updated', { id: string; status: WorkflowStatus; seq: number }>
  | Envelope<'history.appended', { workflow_id: string; event: HistoryEvent }>
  | Envelope<'metrics.tick', MetricsTick>
  | Envelope<'stream.gap', { missed: number }>

const TYPES = new Set<string>([
  'job.enqueued', 'job.started', 'job.completed', 'job.failed', 'job.retrying', 'job.dead',
  'queue.paused', 'queue.resumed', 'queue.resized', 'queue.throttled', 'queue.unthrottled', 'worker.heartbeat', 'worker.left',
  'workflow.updated', 'history.appended', 'metrics.tick', 'stream.gap',
])

/** Runtime check for messages arriving from the network. */
export function isRealtimeEvent(value: unknown): value is RealtimeEvent {
  if (typeof value !== 'object' || value === null) return false
  const e = value as Record<string, unknown>
  return e.v === 1 && typeof e.id === 'string' && typeof e.ts === 'number' && typeof e.type === 'string' && TYPES.has(e.type) && typeof e.data === 'object'
}

export type ConnectionStatus = 'connecting' | 'open' | 'closed' | 'reconnecting'
