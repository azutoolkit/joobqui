export interface WorkerNode {
  id: string
  host: string
  pid: number
  version: string
  started_at: number
  status: string
  queues: string[]
  concurrency: number
  fibers_active: number
  rss_kb: number
  cpu_pct: number
  last_heartbeat: number
  sdk_language?: string
  sdk_version?: string | null
  service_name?: string | null
  team?: string | null
  active_leases?: number
  poll_latency_ms?: number | null
  delivery_mode?: string
}

/** A heartbeat older than this means the node is not reporting. */
export const STALE_HEARTBEAT_MS = 30_000
