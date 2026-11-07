import type { Throttle } from '~/types/queue'

/** The server's bounds (src/services/api/queue_throttles.cr). */
export const THROTTLE_LIMITS = [1, 100_000] as const
export const THROTTLE_PERIODS_MS = [1_000, 86_400_000] as const

/** The periods the console offers by name; anything else is entered in milliseconds. */
export const THROTTLE_PERIODS = [
  { ms: 1_000, label: 'per second', unit: 's' },
  { ms: 60_000, label: 'per minute', unit: 'min' },
  { ms: 3_600_000, label: 'per hour', unit: 'h' },
  { ms: 86_400_000, label: 'per day', unit: 'day' },
] as const

/** "10 / min", "100 / 5 min", "3 / 1500 ms". */
export function formatThrottle(throttle: Pick<Throttle, 'limit' | 'period_ms'>): string {
  const { limit, period_ms: ms } = throttle
  const unit = [...THROTTLE_PERIODS].reverse().find((p) => ms % p.ms === 0)
  if (!unit) return `${limit} / ${ms} ms`
  const count = ms / unit.ms
  return `${limit} / ${count === 1 ? '' : `${count} `}${unit.unit}`
}

/** The reason the server would refuse these values (422), or null when they are fine. */
export function throttleProblem(limit: number, periodMs: number): string | null {
  if (!Number.isInteger(limit) || limit < THROTTLE_LIMITS[0] || limit > THROTTLE_LIMITS[1]) return `The limit must be a whole number from ${THROTTLE_LIMITS[0]} to ${THROTTLE_LIMITS[1].toLocaleString('en-US')}.`
  if (!Number.isInteger(periodMs) || periodMs < THROTTLE_PERIODS_MS[0] || periodMs > THROTTLE_PERIODS_MS[1]) return `The period must be a whole number of milliseconds from ${THROTTLE_PERIODS_MS[0].toLocaleString('en-US')} (1 s) to ${THROTTLE_PERIODS_MS[1].toLocaleString('en-US')} (1 day).`
  return null
}
