import { defineStore } from 'pinia'
import { computed, ref } from 'vue'
import { getApi } from '~/services/api/registry'
import { WINDOWS, type Kpis, type MetricsTick, type RangeKey, type SeriesPoint, type TelemetrySummary } from '~/types/telemetry'
import { createLatest } from '~/utils/latest'

const EMPTY_KPIS: Kpis = { active_workflows: 0, throughput_per_sec: 0, failed_workflows: 0, dlq_count: 0, worker_nodes: 0, p99_ms: null }

export const useTelemetryStore = defineStore('telemetry', () => {
  const range = ref<RangeKey>('15m')
  const summary = ref<TelemetrySummary | null>(null)
  const kpis = ref<Kpis>(EMPTY_KPIS)
  const previous = ref<Kpis | null>(null)
  const loading = ref(false)
  const error = ref<string | null>(null)

  const loaded = computed(() => summary.value !== null)

  const begin = createLatest()

  async function load(next: RangeKey = range.value): Promise<void> {
    range.value = next
    loading.value = true
    const current = begin()
    try {
      const result = await getApi().telemetry.summary(next)
      if (!current()) return
      summary.value = result
      previous.value ??= result.kpis
      kpis.value = result.kpis
      error.value = null
    } catch (e) {
      if (current()) error.value = e instanceof Error ? e.message : 'Could not load telemetry'
    } finally {
      if (current()) loading.value = false
    }
  }

  /** Appends a live sample so the charts move without refetching. */
  function applyTick(tick: MetricsTick): void {
    kpis.value = tick.kpis
    const s = summary.value
    if (!s) return
    const { stepMs, points } = WINDOWS[s.window]
    const push = (series: SeriesPoint[], v: number | null) => {
      if (v === null) return
      const last = series[series.length - 1]
      if (last && tick.ts - last.t < stepMs) return
      series.push({ t: tick.ts, v })
      if (series.length > points) series.shift()
    }
    push(s.throughput, tick.kpis.throughput_per_sec)
    push(s.latency.p50, tick.latency.p50)
    push(s.latency.p95, tick.latency.p95)
    push(s.latency.p99, tick.latency.p99)
  }

  return { range, summary, kpis, previous, loading, error, loaded, load, applyTick }
})
