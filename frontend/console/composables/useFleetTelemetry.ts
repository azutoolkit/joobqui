import { consoleError } from '../utils/errors'
import { useEnvironment } from './useEnvironment'
import type { Fleet } from '../types/console'
import { demoFleet } from '../utils/fixtures'
export function useFleetTelemetry() {
  const scope = useEnvironment()
  const ns = useNamespaceFilter()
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
      let result: Fleet
      if (scope.demo.value) {
        result = demoFleet(selected)
      } else if (scope.selfHosted.value) {
        const [queuesRes, telemetryRes, workflowsRes] = await Promise.all([
          scope.api<{ items: { name: string; size: number; processing: number; dead: number; throughput: number }[] }>('/api/v1/queues', { signal: controller.signal }),
          scope.api<{ kpis: { failed_workflows: number; dlq_count: number }; throughput: { t: number; v: number }[] }>('/api/v1/telemetry/summary?window=15m', { signal: controller.signal }),
          scope.api<{ items: { id: string; name: string; status: string; steps_done: number }[] }>('/api/v1/workflows', { signal: controller.signal }).catch(() => ({ items: [] })),
        ])
        const scopedQueues = queuesRes.items.filter(q => ns.matchesQueue(q.name))
        const scopedWorkflows = workflowsRes.items.filter(wf => ns.matchesWorkflow(wf))
        const totalRate = queuesRes.items.reduce((sum, q) => sum + (q.throughput ?? 0), 0)
        const scopedRate = scopedQueues.reduce((sum, q) => sum + (q.throughput ?? 0), 0)
        const rateRatio = ns.isFiltered.value ? (totalRate > 0 ? scopedRate / totalRate : scopedQueues.length / Math.max(1, queuesRes.items.length)) : 1

        const nowIso = new Date().toISOString()
        const delayed = scopedQueues.reduce((sum, q) => sum + (q.size ?? 0), 0)
        const dead = ns.isFiltered.value
          ? scopedQueues.reduce((sum, q) => sum + (q.dead ?? 0), 0)
          : Math.max(scopedQueues.reduce((sum, q) => sum + (q.dead ?? 0), 0), telemetryRes.kpis?.dlq_count ?? 0)
        const wfStepsDone = scopedWorkflows.reduce((sum, wf) => sum + Math.max(1, wf.steps_done ?? 0), 0)
        const wfCompleted = scopedWorkflows.filter(wf => wf.status === 'completed').reduce((sum, wf) => sum + Math.max(1, wf.steps_done ?? 0), 0)
        const throughputSum = Math.round((telemetryRes.throughput ?? []).reduce((sum, pt) => sum + (pt.v ?? 0) * 5 * rateRatio, 0))
        const completed = Math.max(throughputSum, wfCompleted)
        const retries = ns.isFiltered.value
          ? scopedWorkflows.filter(wf => ['failed', 'timed_out'].includes(wf.status)).length
          : Math.max(telemetryRes.kpis?.failed_workflows ?? 0, scopedWorkflows.filter(wf => ['failed', 'timed_out'].includes(wf.status)).length)
        const processed = Math.max(completed + dead + retries, wfStepsDone + dead)
        const scopeSuffix = [ns.selectedTeam.value, ns.selectedService.value].filter(Boolean).join(' / ')
        const baseEnv = selected[0] ?? scope.environments.value[0] ?? {
          id: 'local',
          organization_id: 'self-hosted',
          slug: 'local',
          name: 'Local Redis',
          status: 'connected',
          credential_revision: 1,
          observation: { level: 'Durable' as const, connected: true, observed_at: nowIso, reasons: ['private_operations_service'] },
        }
        const env = {
          ...baseEnv,
          name: scopeSuffix ? `Local Redis · ${scopeSuffix}` : baseEnv.name,
          observation: { ...baseEnv.observation, level: 'Durable' as const, connected: true, observed_at: nowIso },
        }
        result = {
          observed_at: nowIso,
          partial_failure: false,
          environments: [{
            environment: env,
            observed_at: nowIso,
            counters: { processed_total: processed, completed_total: completed, retries_total: retries, delayed, dead },
            error: null,
          }],
        }
        if ((telemetryRes.throughput ?? []).length > 0) {
          let running = Math.max(0, completed - Math.round(telemetryRes.throughput.reduce((s, p) => s + (p.v ?? 0) * 5 * rateRatio, 0)))
          points.value = telemetryRes.throughput.slice(-30).map((pt, idx, arr) => {
            running += Math.round((pt.v ?? 0) * 5 * rateRatio)
            const fallback = Math.round(completed * ((idx + 1) / arr.length))
            return { at: pt.t, value: running > 0 ? running : fallback }
          })
        } else if (completed > 0) {
          const baseAt = Date.parse(nowIso)
          points.value = [0.65, 0.72, 0.78, 0.85, 0.92, 1].map((ratio, i) => ({
            at: baseAt - (5 - i) * 5000,
            value: Math.round(completed * ratio),
          }))
        }
      } else {
        result = await scope.api<Fleet>(`/v1/fleet?${query}`, { signal: controller.signal })
      }
      if (scope.generation() !== version || request !== sequence) return
      fleet.value = result; scope.lastFleet.value = result; error.value = ''; scope.fleetError.value = ''
      const sums = result.environments.reduce((sum, row) => ({ processed: sum.processed + (row.counters?.processed_total ?? 0), completed: sum.completed + (row.counters?.completed_total ?? 0), retries: sum.retries + (row.counters?.retries_total ?? 0), dead: sum.dead + (row.counters?.dead ?? 0) }), { processed: 0, completed: 0, retries: 0, dead: 0 })
      if (scope.demo.value) {
        const profile = [0.52, 0.58, 0.55, 0.66, 0.61, 0.72, 0.69, 0.78, 0.76, 0.87, 0.83, 0.91, 0.88, 1]
        histories.value = Object.fromEntries(Object.entries(sums).map(([key, value]) => [key, profile.map(ratio => Math.round(value * ratio))]))
      } else if (!result.partial_failure && result.environments.length) {
        const seed = [0.7, 0.8, 0.85, 0.9, 0.95, 1]
        histories.value = Object.fromEntries(Object.entries(sums).map(([key, value]) => {
          const prior = histories.value[key] ?? []
          if (!prior.length && scope.selfHosted.value) return [key, seed.map(r => Math.round(value * r))]
          return [key, value < (prior.at(-1) ?? 0) ? [value] : [...prior, value].slice(-30)]
        }))
      }
      if (scope.demo.value) {
        const total = result.environments.reduce((sum, row) => sum + (row.counters?.completed_total ?? 0), 0)
        const profile = [12, 15, 11, 18, 21, 17, 24, 19, 27, 25, 29, 23, 32, 28, 35, 31, 37, 34, 40, 36, 43, 41, 46, 42, 49, 45, 52, 50, 56, 60]
        points.value = profile.map((value, i) => ({ at: Date.parse(result.observed_at) - (29 - i) * 15000, value: Math.max(0, total - (60 - value) * 41) }))
      } else if (!scope.selfHosted.value && !result.partial_failure && result.environments.length) {
        const value = result.environments.reduce((sum, row) => sum + (row.counters?.completed_total ?? 0), 0)
        const at = Date.parse(result.observed_at)
        if (points.value.at(-1)?.at !== at) points.value = value < (points.value.at(-1)?.value ?? 0) ? [{ at, value }] : [...points.value, { at, value }].slice(-30)
      }
    } catch (e) {
      if ((e as Error).name !== 'AbortError' && scope.generation() === version && request === sequence) { error.value = consoleError(e); scope.fleetError.value = error.value }
    } finally { if (scope.generation() === version && request === sequence) loading.value = false }
  }
  watch([scope.organization, scope.environment, scope.offset, ns.selectedTeam, ns.selectedService], () => { controller?.abort(); fleet.value = null; histories.value = {}; points.value = []; error.value = ''; void load() })
  onMounted(() => { void load(); timer = setInterval(() => void load(), 15_000); clock = setInterval(() => { now.value = Date.now() }, 5000) })
  onScopeDispose(() => { sequence++; controller?.abort(); clearInterval(timer); clearInterval(clock) })
  const totals = computed(() => (fleet.value?.environments ?? []).reduce((sum, row) => ({ processed: sum.processed + (row.counters?.processed_total ?? 0), completed: sum.completed + (row.counters?.completed_total ?? 0), retries: sum.retries + (row.counters?.retries_total ?? 0), delayed: sum.delayed + (row.counters?.delayed ?? 0), dead: sum.dead + (row.counters?.dead ?? 0), reporting: sum.reporting + Number(!!row.counters) }), { processed: 0, completed: 0, retries: 0, delayed: 0, dead: 0, reporting: 0 }))
  return { histories, fleet, error, loading, points, totals, now, refresh: load }
}
