import { defineStore } from 'pinia'
import { computed, ref } from 'vue'
import { getApi } from '~/services/api/registry'
import { WINDOWS, type Kpis, type MetricsTick, type RangeKey, type SeriesPoint, type TelemetrySummary } from '~/types/telemetry'
import { createLatest } from '~/utils/latest'

const EMPTY_KPIS: Kpis = { active_workflows: 0, throughput_per_sec: 0, failed_workflows: 0, dlq_count: 0, worker_nodes: 0, p99_ms: null }

export const useTelemetryStore = defineStore('telemetry', () => {
  const environmentApi = getApi()
  const range = ref<RangeKey>('15m')
  /** The queue whose latency is charted; null = all queues together. */
  const queue = ref<string | null>(null)
  const summary = ref<TelemetrySummary | null>(null)
  const kpis = ref<Kpis>(EMPTY_KPIS)
  const previous = ref<Kpis | null>(null)
  const loading = ref(false)
  const error = ref<string | null>(null)

  const loaded = computed(() => summary.value !== null)

  const begin = createLatest()

  async function load(next: RangeKey = range.value): Promise<void> {
    range.value = next
    const only = queue.value
    loading.value = true
    const current = begin()
    try {
      const result = await environmentApi.telemetry.summary(next, only ?? undefined)
      if (!current()) return
      summary.value = result
      queue.value = result.queue ?? null // a server that cannot filter by queue answers for all of them
      previous.value ??= result.kpis
      kpis.value = result.kpis
      error.value = null
    } catch (e) {
      if (current()) {
        error.value = e instanceof Error ? e.message : 'Could not load telemetry'
        queue.value = summary.value?.queue ?? null // the chart still shows what it did before
      }
    } finally {
      if (current()) loading.value = false
    }
  }

  /** Charts one queue's latency, or all queues together (null). */
  function selectQueue(next: string | null): Promise<void> {
    queue.value = next
    return load()
  }

  /** Appends a live sample so the charts move without refetching. */
  function applyTick(tick: MetricsTick): void {
    const s = summary.value
    // What counts is the queue of the summary on screen, not the one asked for, which may still be loading. The
    // tick's own `latency` is of all queues together; a chart of one queue takes that queue's numbers from
    // `latency_by_queue`. A server that sends none (an older one) leaves the loaded numbers alone; one that sends
    // the field without this queue means it ran no job in the last minute: no new point, and no p99 to show.
    const filtered = s?.queue !== undefined
    const byQueue = tick.latency_by_queue
    const own = s?.queue !== undefined && byQueue && Object.hasOwn(byQueue, s.queue) ? byQueue[s.queue] : undefined
    const p99_ms = own ? Math.round(own.p99) : byQueue ? null : kpis.value.p99_ms
    kpis.value = filtered ? { ...tick.kpis, p99_ms } : tick.kpis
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
    const latency = filtered ? own : tick.latency
    if (!latency) return
    push(s.latency.p50, latency.p50)
    push(s.latency.p95, latency.p95)
    push(s.latency.p99, latency.p99)
  }

  return { range, queue, selectQueue, summary, kpis, previous, loading, error, loaded, load, applyTick }
})
