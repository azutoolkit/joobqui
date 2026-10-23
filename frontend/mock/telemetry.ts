import { WINDOWS, type Kpis, type RangeKey, type SeriesPoint, type TelemetrySummary } from '~/types/telemetry'
import { Prng } from '~/utils/prng'

const DAY = 86_400_000

/** Smooth daily rhythm with a seeded, per-bucket jitter, so the same time always gives the same value. */
export function throughputAt(t: number, seed = 11): number {
  const phase = (t % DAY) / DAY
  const rhythm = 1 + 0.45 * Math.sin(2 * Math.PI * (phase - 0.25))
  const jitter = new Prng(seed ^ Math.floor(t / 1000)).gaussian() * 0.06
  return Math.max(0, 140 * rhythm * (1 + jitter))
}

export function latencyAt(t: number, percentile: 50 | 95 | 99, seed = 23): number {
  const base = { 50: 38, 95: 120, 99: 260 }[percentile]
  const load = throughputAt(t, seed) / 140
  const jitter = new Prng(seed ^ Math.floor(t / 1000) ^ percentile).gaussian() * 0.1
  return Math.max(1, base * (0.8 + 0.4 * load) * (1 + jitter))
}

export function series(window: RangeKey, now: number, f: (t: number) => number): SeriesPoint[] {
  const { points, stepMs } = WINDOWS[window]
  const end = Math.floor(now / stepMs) * stepMs
  return Array.from({ length: points }, (_, i) => {
    const t = end - (points - 1 - i) * stepMs
    return { t, v: Math.round(f(t) * 10) / 10 }
  })
}

/** A queue's own latency: the same shape as the whole system's, scaled and re-seeded by the queue's name. */
const queueSeed = (queue: string) => [...queue].reduce((sum, c) => sum * 31 + c.charCodeAt(0), 7) & 0xffff
const queueScale = (queue: string) => 0.6 + (queueSeed(queue) % 90) / 100

export const queueLatencyAt = (queue: string, t: number, percentile: 50 | 95 | 99) => latencyAt(t, percentile, queueSeed(queue)) * queueScale(queue)

export function summary(window: RangeKey, now: number, kpis: Kpis, queue?: string, queues: string[] = []): TelemetrySummary {
  const latency = (p: 50 | 95 | 99) =>
    queue === undefined ? series(window, now, (t) => latencyAt(t, p))
      : queues.includes(queue) ? series(window, now, (t) => queueLatencyAt(queue, t, p)) : []
  const p99 = latency(99)
  return {
    window,
    kpis: queue === undefined ? kpis : { ...kpis, p99_ms: p99.length ? Math.round(p99[p99.length - 1]!.v) : null },
    throughput: series(window, now, (t) => throughputAt(t)),
    latency: { p50: latency(50), p95: latency(95), p99 },
    ...(queue === undefined ? {} : { queue }),
    queues,
  }
}
