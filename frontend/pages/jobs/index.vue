<script setup lang="ts">
import { Search } from 'lucide-vue-next'
import { LISTED_STATES, type ListedState } from '~/types/job'
import { titleCase } from '~/utils/format'

useHead({ title: 'Jobs · JoobQ Console' })
const queues = useQueueStore()
const workers = useWorkerStore()
const ns = useNamespaceFilter()
const jobs = useJobStore()
const route = useRoute()
const router = useRouter()

const filteredQueues = computed(() => queues.queues.filter((q) => ns.matchesQueue(q.name)))

const lookup = ref('')
const state = ref<ListedState>(LISTED_STATES.includes(route.query.state as ListedState) ? (route.query.state as ListedState) : 'delayed')
const queue = ref<string | null>(typeof route.query.queue === 'string' ? route.query.queue : null)

onMounted(async () => {
  await Promise.all([queues.load(), workers.load()])
  if (state.value === 'waiting' && queue.value === null) queue.value = filteredQueues.value[0]?.name ?? queues.queues[0]?.name ?? null
  await jobs.show(state.value, byQueue(state.value) ? queue.value : null)
})

watch([() => ns.selectedTeam.value, () => ns.selectedService.value, () => ns.selectedWorker.value], () => {
  if (queue.value && !ns.matchesQueue(queue.value)) {
    const nextQueue = state.value === 'waiting' ? (filteredQueues.value[0]?.name ?? null) : null
    pickQueue(nextQueue)
  }
})

function pick(next: ListedState) {
  state.value = next
  if (next === 'waiting' && queue.value === null) queue.value = filteredQueues.value[0]?.name ?? queues.queues[0]?.name ?? null
  const scoped = byQueue(next) ? queue.value : null
  void router.replace({ query: { state: next, ...(scoped ? { queue: scoped } : {}) } })
  void jobs.show(next, scoped)
}

function pickQueue(name: string | null) {
  queue.value = name
  void router.replace({ query: { state: state.value, ...(name ? { queue: name } : {}) } })
  void jobs.show(state.value, name)
}

function find() {
  const jid = lookup.value.trim()
  if (jid) void router.push(`/jobs/${encodeURIComponent(jid)}`)
}

// The delayed set is one set for every queue, so those two lists cannot be narrowed to a queue.
function byQueue(s: ListedState) {
  return s === 'waiting' || s === 'processing'
}

const description = computed(() => (jobs.total === null ? 'Jobs by state.' : `${jobs.total} ${state.value} job${jobs.total === 1 ? '' : 's'}`))
</script>

<template>
  <PageHeader title="Jobs" :description="description">
    <form class="flex w-full min-w-0 items-center gap-2 sm:w-auto" role="search" @submit.prevent="find">
      <Input v-model="lookup" class="min-w-0 flex-1 font-mono text-xs sm:w-72 sm:flex-none" placeholder="Find a job by jid" aria-label="Job id" />
      <Button type="submit" variant="outline" :disabled="!lookup.trim()"><Search /> Find</Button>
    </form>
  </PageHeader>

  <div class="flex flex-wrap items-center gap-3">
    <Tabs :model-value="state" @update:model-value="(v) => pick(v as ListedState)">
      <TabsList>
        <TabsTrigger v-for="s in LISTED_STATES" :key="s" :value="s">{{ titleCase(s) }}</TabsTrigger>
      </TabsList>
    </Tabs>
    <Select v-if="byQueue(state)" :model-value="queue ?? 'all'" @update:model-value="(v) => pickQueue(v === 'all' ? null : String(v))">
      <SelectTrigger class="w-44" aria-label="Queue"><SelectValue /></SelectTrigger>
      <SelectContent>
        <SelectItem v-if="state !== 'waiting'" value="all">All queues</SelectItem>
        <SelectItem v-for="q in filteredQueues" :key="q.name" :value="q.name">{{ q.name }}</SelectItem>
      </SelectContent>
    </Select>
  </div>

  <JobTable />
</template>
