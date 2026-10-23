<script setup lang="ts">
import { ArrowLeft } from 'lucide-vue-next'

const route = useRoute()
const name = computed(() => String(route.params.name))
useHead({ title: computed(() => `${name.value} · JoobQ Console`) })
const queues = useQueueStore()
const jobs = useJobStore()

onMounted(async () => {
  await queues.load()
  await jobs.show('waiting', name.value)
})
watch(name, () => void jobs.show('waiting', name.value))

const queue = computed(() => queues.byName(name.value))
const description = computed(() => (queue.value ? `${queue.value.size} waiting · ${queue.value.processing} running · ${queue.value.dead} dead` : 'Waiting jobs, next to run first.'))
</script>

<template>
  <PageHeader :title="name" :description="description">
    <Button variant="outline" as-child><NuxtLink to="/queues"><ArrowLeft /> Queues</NuxtLink></Button>
    <Button variant="outline" as-child><NuxtLink :to="`/jobs?state=processing&queue=${encodeURIComponent(name)}`">Running</NuxtLink></Button>
    <Button variant="outline" as-child><NuxtLink to="/jobs?state=delayed">Delayed</NuxtLink></Button>
  </PageHeader>
  <JobTable />
</template>
