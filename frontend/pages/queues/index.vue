<script setup lang="ts">
import { Layers } from 'lucide-vue-next'
import { toast } from 'vue-sonner'
import { formatThrottle } from '~/utils/throttle'

useHead({ title: 'Queues · JoobQ Console' })
const store = useQueueStore()
const workers = useWorkerStore()
const ns = useNamespaceFilter()
onMounted(() => {
  void store.load()
  void workers.load()
})

const filteredQueues = computed(() => store.queues.filter((q) => ns.matchesQueue(q.name)))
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

// The store updates the card at once and rolls it back if the server refuses; the toast says which.
async function act(label: string, run: () => Promise<unknown>) {
  try {
    await run()
    toast.success(label)
  } catch (e) {
    toastFailure(`${label} failed, change reverted`, e)
  }
}
</script>

<template>
  <PageHeader title="Queues" :description="`${filteredTotals.size} waiting · ${filteredTotals.processing} running · ${filteredTotals.dead} dead${ns.isFiltered.value ? ` (${filteredQueues.length} of ${store.queues.length} queues)` : ''}`"><ExportLinks kind="queues" /></PageHeader>
  <p v-if="store.error" class="rounded-lg border border-danger/40 bg-danger/10 px-4 py-3 text-sm text-danger" role="alert">{{ store.error }}</p>

  <div v-if="!store.loaded" class="grid gap-4 md:grid-cols-2 xl:grid-cols-3"><Skeleton v-for="i in 3" :key="i" class="h-72" /></div>
  <EmptyState v-else-if="filteredQueues.length === 0" :icon="Layers" :title="ns.isFiltered.value ? 'No queues match the active filter' : 'No queues'" :description="ns.isFiltered.value ? 'Clear the team or service namespace filter to view all queues.' : 'Queues appear once a worker registers them.'" />
  <div v-else class="grid gap-4 md:grid-cols-2 xl:grid-cols-3">
    <QueueCard
      v-for="q in filteredQueues"
      :key="q.name"
      :queue="q"
      @pause="act(`${q.name} paused`, () => store.setPaused(q.name, true))"
      @resume="act(`${q.name} resumed`, () => store.setPaused(q.name, false))"
      @clear="act(`${q.name} cleared`, () => store.clear(q.name))"
      @concurrency="(n: number) => act(`${q.name} concurrency set to ${n}`, () => store.setConcurrency(q.name, n))"
      @throttle="(limit: number, ms: number) => act(`${q.name} throttled to ${formatThrottle({ limit, period_ms: ms })} for SDK workers`, () => store.setThrottle(q.name, limit, ms))"
      @unthrottle="act(`${q.name} throttle removed`, () => store.clearThrottle(q.name))"
    />
  </div>
</template>
