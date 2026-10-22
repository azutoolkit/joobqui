import type { Kpis, RangeKey, SeriesPoint, TelemetrySummary } from '~/types/telemetry'
import { Prng } from '~/utils/prng'

/** Points per window and spacing between them. */
export const WINDOWS: Record<RangeKey, { points: number; stepMs: number }> = {
  '1m': { points: 60, stepMs: 1000 },
  '15m': { points: 90, stepMs: 10_000 },
  '1h': { points: 120, stepMs: 30_000 },
  '24h': { points: 144, stepMs: 600_000 },
  '7d': { points: 168, stepMs: 3_600_000 },
}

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

export function summary(window: RangeKey, now: number, kpis: Kpis): TelemetrySummary {
  return {
    window,
    kpis,
    throughput: series(window, now, (t) => throughputAt(t)),
    latency: {
      p50: series(window, now, (t) => latencyAt(t, 50)),
      p95: series(window, now, (t) => latencyAt(t, 95)),
      p99: series(window, now, (t) => latencyAt(t, 99)),
    },
  }
}
