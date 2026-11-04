<script setup lang="ts">
import { Activity, AlertTriangle, Cpu, Gauge, GitBranch, Layers, Pause, Play, Timer, Users, Zap } from 'lucide-vue-next'
import { toast } from 'vue-sonner'
import { RANGES, type RangeKey } from '~/types/telemetry'
import { formatDuration } from '~/utils/format'

useHead({ title: 'Overview · JoobQ Console' })

const telemetry = useTelemetryStore()
const queues = useQueueStore()
const workers = useWorkerStore()
const ns = useNamespaceFilter()
const router = useRouter()
const api = () => useJoobqApi()
const { canOperate, operatorTitle } = useRole()

onMounted(() => {
  void telemetry.load()
  void queues.load()
  void workers.load()
})

const filteredQueues = computed(() => queues.queues.filter((q) => ns.matchesQueue(q.name)))
const filteredTotals = computed(() =>
  filteredQueues.value.reduce(
    (acc, q) => ({
      size: acc.size + q.size,
      processing: acc.processing + q.processing,
      dead: acc.dead + q.dead,
    }),
    { size: 0, processing: 0, dead: 0 },
  ),
)

const k = computed(() => {
  const baseKpi = telemetry.kpis
  if (!ns.isFiltered.value) return baseKpi
  return {
    ...baseKpi,
    worker_nodes: ns.matchingWorkers.value.length,
    dlq_count: filteredTotals.value.dead,
  }
})
const base = computed(() => telemetry.previous)
const tail = (points: { v: number }[] | undefined) => (points ?? []).slice(-30).map((p) => p.v)
const summary = computed(() => telemetry.summary)
const loading = computed(() => !telemetry.loaded) // also true before the first request starts

const throughput = computed(() => [{ label: 'Jobs / s', points: summary.value?.throughput ?? [], color: '--active', fill: true }])
const latency = computed(() => [
  { label: 'p50', points: summary.value?.latency.p50 ?? [], color: '--success' },
  { label: 'p95', points: summary.value?.latency.p95 ?? [], color: '--warning' },
  { label: 'p99', points: summary.value?.latency.p99 ?? [], color: '--danger' },
])
const hasLatency = computed(() => (summary.value?.latency.p99.length ?? 0) > 0)
const { supports, capabilities } = useCapabilities()
// Optional in the contract: absent on older servers means no, unlike the other features.
const byQueue = computed(() => capabilities.value?.features.latency_by_queue === true)

const busy = ref<string | null>(null)
async function action(name: string, run: () => Promise<unknown>, message: string) {
  busy.value = name
  try {
    await run()
    toast.success(message)
  } catch (e) {
    toastFailure(`${message.replace(/\.$/, '')} failed`, e)
  } finally {
    busy.value = null
  }
}
async function setAll(paused: boolean) {
  const failed = await queues.setAllPaused(paused)
  if (failed.length) throw new Error(`Could not change: ${failed.join(', ')}`)
}
const drain = () => action('drain', () => setAll(true), 'All queues paused: workers finish what they hold, then idle.')
const resume = () => action('resume', () => setAll(false), 'All queues resumed.')
const trigger = () => action('test', async () => router.push(`/workflows/${encodeURIComponent((await api().triggerTestWorkflow()).id)}`), 'Test workflow started.')
</script>

<template>
  <PageHeader title="Overview" description="Live health of workflows, queues and workers.">
    <ToggleGroup type="single" :model-value="telemetry.range" aria-label="Time range" @update:model-value="(v) => v && telemetry.load(v as RangeKey)">
      <ToggleGroupItem v-for="r in RANGES" :key="r" :value="r">{{ r }}</ToggleGroupItem>
    </ToggleGroup>
  </PageHeader>

  <p v-if="telemetry.error" class="rounded-lg border border-danger/40 bg-danger/10 px-4 py-3 text-sm text-danger" role="alert">{{ telemetry.error }}</p>

  <section aria-label="Key metrics" class="grid grid-cols-1 gap-4 sm:grid-cols-2 xl:grid-cols-5">
    <KpiCard label="Active workflows" :value="k.active_workflows" :baseline="base?.active_workflows" :icon="GitBranch" :loading="loading" />
    <KpiCard label="Jobs/s" :value="k.throughput_per_sec" :baseline="base?.throughput_per_sec" :icon="Zap" :format="(n) => n.toFixed(1)" :series="tail(summary?.throughput)" :loading="loading" />
    <KpiCard label="Failed / DLQ" :value="k.failed_workflows + k.dlq_count" :baseline="base ? base.failed_workflows + base.dlq_count : null" :icon="AlertTriangle" rising-is-bad :loading="loading" />
    <KpiCard label="Worker nodes" :value="k.worker_nodes" :baseline="base?.worker_nodes" :icon="Cpu" :loading="loading" />
    <KpiCard :label="telemetry.queue ? `p99 · ${telemetry.queue}` : 'p99'" :value="k.p99_ms" :baseline="telemetry.queue ? null : base?.p99_ms" :icon="Timer" :format="formatDuration" :series="tail(summary?.latency.p99)" rising-is-bad :loading="loading" />
  </section>

  <section class="grid gap-4 lg:grid-cols-5">
    <Card class="lg:col-span-3">
      <CardHeader><CardTitle>Throughput</CardTitle><CardDescription>Completed jobs per second</CardDescription></CardHeader>
      <CardContent><Skeleton v-if="!telemetry.loaded" class="h-60" /><TimeSeriesChart v-else :series="throughput" /></CardContent>
    </Card>
    <Card class="lg:col-span-2">
      <CardHeader class="flex-row items-start justify-between gap-2 space-y-0">
        <div class="space-y-1.5"><CardTitle>Latency</CardTitle><CardDescription>Time from start to finish{{ telemetry.queue ? ` · ${telemetry.queue}` : '' }}</CardDescription></div>
        <Select v-if="byQueue && (summary?.queues?.length ?? 0) > 0" :model-value="telemetry.queue ?? 'all'" @update:model-value="(v) => telemetry.selectQueue(v === 'all' ? null : String(v))">
          <SelectTrigger class="w-36" aria-label="Latency of queue"><SelectValue /></SelectTrigger>
          <SelectContent><SelectItem value="all">All queues</SelectItem><SelectItem v-for="q in (summary?.queues ?? []).filter((qn) => ns.matchesQueue(qn))" :key="q" :value="q">{{ q }}</SelectItem></SelectContent>
        </Select>
      </CardHeader>
      <CardContent>
        <Skeleton v-if="!telemetry.loaded" class="h-60" />
        <TimeSeriesChart v-else-if="hasLatency" :series="latency" unit="ms" />
        <p v-else-if="supports('latency_percentiles')" class="py-16 text-center text-sm text-muted-foreground">{{ telemetry.queue ? `Queue ${telemetry.queue} has run no job in this window.` : 'No job has run in this window, so there are no latency percentiles yet.' }}</p>
        <p v-else class="py-16 text-center text-sm text-muted-foreground">The server does not report latency percentiles.</p>
      </CardContent>
    </Card>
  </section>

  <section class="grid gap-4 lg:grid-cols-5">
    <Card class="lg:col-span-3">
      <CardHeader><CardTitle>Queues</CardTitle><CardDescription>{{ queues.loaded ? `${filteredTotals.size} waiting · ${filteredTotals.processing} running${ns.isFiltered.value ? ` · ${filteredQueues.length} scoped` : ''}` : 'Loading…' }}</CardDescription></CardHeader>
      <CardContent class="space-y-3">
        <div v-for="q in filteredQueues" :key="q.name" class="space-y-1">
          <div class="flex items-center justify-between text-sm">
            <div class="flex flex-wrap items-center gap-1.5">
              <NuxtLink to="/queues" class="font-medium hover:underline">{{ q.name }}</NuxtLink>
              <span
                v-for="t in (ns.queueOwnership.value[q.name]?.teams ?? [])"
                :key="t"
                class="inline-flex items-center gap-0.5 rounded border border-primary/30 bg-primary/10 px-1 py-0.2 font-mono text-[10px] text-primary"
              >
                <Users class="size-2.5" /> {{ t }}
              </span>
              <span
                v-for="s in (ns.queueOwnership.value[q.name]?.services ?? [])"
                :key="s"
                class="inline-flex items-center gap-0.5 rounded border border-border bg-muted/50 px-1 py-0.2 font-mono text-[10px] text-muted-foreground"
              >
                <Layers class="size-2.5" /> {{ s }}
              </span>
            </div>
            <span class="flex items-center gap-2 text-xs text-muted-foreground tabular-nums">
              <StatusBadge v-if="q.paused" status="paused" />{{ q.size }} waiting · {{ q.processing }}/{{ q.concurrency }} busy
            </span>
          </div>
          <Progress :model-value="Math.min(100, (q.processing / Math.max(q.concurrency, 1)) * 100)" :aria-label="`${q.name} utilisation`" />
        </div>
        <Skeleton v-if="!queues.loaded" class="h-16" />
      </CardContent>
    </Card>

    <Card class="lg:col-span-2">
      <CardHeader><CardTitle>Quick actions</CardTitle><CardDescription>Also available from ⌘K</CardDescription></CardHeader>
      <CardContent class="grid gap-2">
        <Button variant="outline" class="justify-start" :disabled="busy !== null || queues.allPaused || !canOperate" :title="operatorTitle" @click="drain"><Pause /> Drain queues</Button>
        <Button variant="outline" class="justify-start" :disabled="busy !== null || !queues.allPaused || !canOperate" :title="operatorTitle" @click="resume"><Play /> Resume queues</Button>
        <Button class="justify-start" :disabled="busy !== null || !canOperate" :title="operatorTitle" @click="trigger"><Activity /> Trigger test workflow</Button>
        <Button variant="ghost" class="justify-start" @click="useUiStore().commandOpen = true"><Gauge /> Open command palette</Button>
      </CardContent>
    </Card>
  </section>
</template>
