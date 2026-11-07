/**
 * At most `limit` claims per `period_ms`, cluster-wide. `config`: from the JoobQ configuration (read-only here;
 * change it there). `console`: set with `PUT /queues/:name/throttle`; the SDK gateway applies it to SDK workers.
 */
export interface Throttle {
  limit: number
  period_ms: number
  source: 'config' | 'console'
}

export interface QueueInfo {
  name: string
  size: number
  processing: number
  dead: number
  workers_total: number
  workers_running: number
  concurrency: number
  paused: boolean
  throttle: Throttle | null
  /** Completed jobs per second over the last sample window. */
  throughput: number
}

export interface DlqEntry {
  jid: string
  queue: string
  failed_at: number
  error: string | null
  /** The full stored job JSON. */
  job: unknown
  /** False for stubs of jobs that could not even be parsed. */
  redrivable: boolean
}

/** What a bulk redrive/purge did to each requested jid. */
export interface BulkOutcome {
  succeeded: number
  missing: string[]
  unredrivable: string[]
  conflicted: string[]
}
