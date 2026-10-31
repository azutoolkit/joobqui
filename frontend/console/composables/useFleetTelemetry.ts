import { consoleError } from '../utils/errors'
import { useEnvironment } from './useEnvironment'
import type { Fleet } from '../types/console'
import { demoFleet } from '../utils/fixtures'
export function useFleetTelemetry() {
  const scope = useEnvironment()
  const fleet = ref<Fleet | null>(null)
  const error = ref('')
  const loading = ref(false)
  const now = ref(Date.now())
  const histories = ref<Record<string, number[]>>({})
  const points = ref<{ at: number; value: number }[]>([])
  let sequence = 0
  let controller: AbortController | undefined
  let timer: ReturnType<typeof setInterval> | undefined
  let clock: ReturnType<typeof setInterval> | undefined
  async function load() {
    const request = ++sequence
    controller?.abort(); controller = new AbortController()
    const version = scope.generation()
    loading.value = true
    try {
      const selected = scope.environments.value.filter(e => !scope.environment.value || e.id === scope.environment.value)
      const query = scope.environment.value ? `environment=${encodeURIComponent(scope.environment.value)}` : `offset=${scope.offset.value}`
      const result = scope.demo.value ? demoFleet(selected) : await scope.api<Fleet>(`/v1/fleet?${query}`, { signal: controller.signal })
      if (scope.generation() !== version || request !== sequence) return
      fleet.value = result; scope.lastFleet.value = result; error.value = ''; scope.fleetError.value = ''
      const sums = result.environments.reduce((sum, row) => ({ processed: sum.processed + (row.counters?.processed_total ?? 0), completed: sum.completed + (row.counters?.completed_total ?? 0), retries: sum.retries + (row.counters?.retries_total ?? 0), dead: sum.dead + (row.counters?.dead ?? 0) }), { processed: 0, completed: 0, retries: 0, dead: 0 })
      if (scope.demo.value) {
        const profile = [0.52, 0.58, 0.55, 0.66, 0.61, 0.72, 0.69, 0.78, 0.76, 0.87, 0.83, 0.91, 0.88, 1]
        histories.value = Object.fromEntries(Object.entries(sums).map(([key, value]) => [key, profile.map(ratio => Math.round(value * ratio))]))
      } else if (!result.partial_failure && result.environments.length) {
        histories.value = Object.fromEntries(Object.entries(sums).map(([key, value]) => { const prior = histories.value[key] ?? []; return [key, value < (prior.at(-1) ?? 0) ? [value] : [...prior, value].slice(-30)] }))
      }
      if (scope.demo.value) {
        const total = result.environments.reduce((sum, row) => sum + (row.counters?.completed_total ?? 0), 0)
        const profile = [12, 15, 11, 18, 21, 17, 24, 19, 27, 25, 29, 23, 32, 28, 35, 31, 37, 34, 40, 36, 43, 41, 46, 42, 49, 45, 52, 50, 56, 60]
        points.value = profile.map((value, i) => ({ at: Date.parse(result.observed_at) - (29 - i) * 15000, value: Math.max(0, total - (60 - value) * 41) }))
      } else if (!result.partial_failure && result.environments.length) {
        const value = result.environments.reduce((sum, row) => sum + (row.counters?.completed_total ?? 0), 0)
        const at = Date.parse(result.observed_at)
        if (points.value.at(-1)?.at !== at) points.value = value < (points.value.at(-1)?.value ?? 0) ? [{ at, value }] : [...points.value, { at, value }].slice(-30)
      }
    } catch (e) {
      if ((e as Error).name !== 'AbortError' && scope.generation() === version && request === sequence) { error.value = consoleError(e); scope.fleetError.value = error.value }
    } finally { if (scope.generation() === version && request === sequence) loading.value = false }
  }
  watch([scope.organization, scope.environment, scope.offset], () => { controller?.abort(); fleet.value = null; histories.value = {}; points.value = []; error.value = ''; void load() })
  onMounted(() => { void load(); timer = setInterval(() => void load(), 15_000); clock = setInterval(() => { now.value = Date.now() }, 5000) })
  onScopeDispose(() => { sequence++; controller?.abort(); clearInterval(timer); clearInterval(clock) })
  const totals = computed(() => (fleet.value?.environments ?? []).reduce((sum, row) => ({ processed: sum.processed + (row.counters?.processed_total ?? 0), completed: sum.completed + (row.counters?.completed_total ?? 0), retries: sum.retries + (row.counters?.retries_total ?? 0), delayed: sum.delayed + (row.counters?.delayed ?? 0), dead: sum.dead + (row.counters?.dead ?? 0), reporting: sum.reporting + Number(!!row.counters) }), { processed: 0, completed: 0, retries: 0, delayed: 0, dead: 0, reporting: 0 }))
  return { histories, fleet, error, loading, points, totals, now, refresh: load }
}
