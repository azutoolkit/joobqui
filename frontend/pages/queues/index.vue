<script setup lang="ts">
import { Layers } from 'lucide-vue-next'
import { toast } from 'vue-sonner'

useHead({ title: 'Queues · JoobQ Console' })
const store = useQueueStore()
onMounted(() => store.load())

// The store updates the card at once and rolls it back if the server refuses; the toast says which.
async function act(label: string, run: () => Promise<unknown>) {
  try {
    await run()
    toast.success(label)
  } catch (e) {
    toast.error(`${label} failed, change reverted`, { description: e instanceof Error ? e.message : undefined })
  }
}
</script>

<template>
  <PageHeader title="Queues" :description="`${store.totals.size} waiting · ${store.totals.processing} running · ${store.totals.dead} dead`" />
  <p v-if="store.error" class="rounded-lg border border-danger/40 bg-danger/10 px-4 py-3 text-sm text-danger" role="alert">{{ store.error }}</p>

  <div v-if="!store.loaded" class="grid gap-4 md:grid-cols-2 xl:grid-cols-3"><Skeleton v-for="i in 3" :key="i" class="h-72" /></div>
  <EmptyState v-else-if="store.queues.length === 0" :icon="Layers" title="No queues" description="Queues appear once a worker registers them." />
  <div v-else class="grid gap-4 md:grid-cols-2 xl:grid-cols-3">
    <QueueCard
      v-for="q in store.queues"
      :key="q.name"
      :queue="q"
      @pause="act(`${q.name} paused`, () => store.setPaused(q.name, true))"
      @resume="act(`${q.name} resumed`, () => store.setPaused(q.name, false))"
      @clear="act(`${q.name} cleared`, () => store.clear(q.name))"
      @concurrency="(n: number) => act(`${q.name} concurrency set to ${n}`, () => store.setConcurrency(q.name, n))"
    />
  </div>
</template>
