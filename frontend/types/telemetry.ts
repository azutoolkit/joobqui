export const RANGES = ['1m', '15m', '1h', '24h', '7d'] as const
export type RangeKey = (typeof RANGES)[number]

export interface SeriesPoint {
  t: number
  v: number
}

export interface Kpis {
  active_workflows: number
  throughput_per_sec: number
  failed_workflows: number
  dlq_count: number
  worker_nodes: number
  /** null when the server does not track latency percentiles. */
  p99_ms: number | null
}

export interface TelemetrySummary {
  window: RangeKey
  kpis: Kpis
  throughput: SeriesPoint[]
  /** Percentile series in milliseconds; empty when unsupported. Of one queue when `queue` is set. */
  latency: { p50: SeriesPoint[]; p95: SeriesPoint[]; p99: SeriesPoint[] }
  /** The queue the latency series (and `kpis.p99_ms`) are of; absent for all queues together. */
  queue?: string
  /** Queues that have run jobs, to pick from; absent on servers that cannot filter by queue. */
  queues?: string[]
}

/** Pushed every few seconds so charts and KPIs advance without polling. */
export interface MetricsTick {
  ts: number
  kpis: Kpis
  /** Latest latency percentiles (ms); null when the server does not track them. */
  latency: { p50: number | null; p95: number | null; p99: number | null }
  /** The same for each queue that ran a job in the last minute; absent on servers that cannot filter by queue. */
  latency_by_queue?: Record<string, { p50: number; p95: number; p99: number }>
}

/** Chart resolution per range: how many points, and the spacing between them. */
export const WINDOWS: Record<RangeKey, { points: number; stepMs: number }> = {
  '1m': { points: 60, stepMs: 1000 },
  '15m': { points: 90, stepMs: 10_000 },
  '1h': { points: 120, stepMs: 30_000 },
  '24h': { points: 144, stepMs: 600_000 },
  '7d': { points: 168, stepMs: 3_600_000 },
}
