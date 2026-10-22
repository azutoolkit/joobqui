<script setup lang="ts">
import { Cpu } from 'lucide-vue-next'

useHead({ title: 'Workers · JoobQ Console' })
const store = useWorkerStore()
const { supports } = useCapabilities()
const now = useClock()
onMounted(() => store.load())
</script>

<template>
  <PageHeader title="Workers" :description="`${store.healthy.length} of ${store.list.length} nodes reporting`" />
  <UnsupportedState v-if="!supports('worker_registry')" feature="the worker registry (joobq 0.4.2+)" />
  <template v-else>
    <p v-if="store.error" class="rounded-lg border border-danger/40 bg-danger/10 px-4 py-3 text-sm text-danger" role="alert">{{ store.error }}</p>
    <div v-if="!store.loaded" class="grid gap-4 md:grid-cols-2 xl:grid-cols-3"><Skeleton v-for="i in 3" :key="i" class="h-60" /></div>
    <EmptyState v-else-if="store.list.length === 0" :icon="Cpu" title="No workers connected" description="Start a worker process; it registers itself and shows up here within seconds." />
    <div v-else class="grid gap-4 md:grid-cols-2 xl:grid-cols-3">
      <WorkerCard v-for="w in store.list" :key="w.id" :worker="w" :stale="store.isStale(w)" :now="now" />
    </div>
  </template>
</template>
