<script setup lang="ts">
import { GitBranch, RefreshCw, Search } from 'lucide-vue-next'

/**
 * The workflows the server or a worker has registered, shown whether or not a run exists (the page loads them). There can be
 * thousands, so this is a filter over a list read a page at a time, in a box of fixed height; "Start" asks the page to open its dialog.
 */
const emit = defineEmits<{ start: [name: string] }>()
const store = useWorkflowStore()
const ns = useNamespaceFilter()
const { canOperate, operatorTitle } = useRole()
const filter = ref(store.definitionsQuery)
watchDebounced(filter, (q) => { store.definitionsQuery = q; void store.loadDefinitions() }, { debounce: 250 })
// What the list answers, not what is typed: the header must not claim a search whose answer has not arrived.
const filtering = computed(() => store.definitionsApplied !== '' || ns.isFiltered.value)
const visibleDefinitions = computed(() => store.definitions.filter((d) => ns.matchesWorkflowName(d.name)))
const visibleTotal = computed(() => (ns.isFiltered.value ? visibleDefinitions.value.length : store.definitionsTotal))
const count = (n: number) => n.toLocaleString('en-US')
</script>

<template>
  <section class="grid gap-3" aria-label="Registered workflows" data-testid="registered-workflows">
    <div class="flex flex-wrap items-center justify-between gap-2">
      <p class="text-sm text-muted-foreground" aria-live="polite" data-testid="registered-total">
        <template v-if="store.definitionsLoaded"><span class="font-medium text-foreground">{{ count(visibleTotal) }}</span> {{ filtering ? (visibleTotal === 1 ? 'match' : 'matches') : 'registered' }}</template>
      </p>
      <div class="flex items-center gap-1">
        <div class="relative">
          <Search class="pointer-events-none absolute left-2.5 top-2 size-4 text-muted-foreground" aria-hidden="true" />
          <Input v-model="filter" class="h-8 w-64 pl-8" placeholder="Filter registered workflows" aria-label="Filter the registered workflows" />
        </div>
        <Button variant="ghost" size="icon-sm" aria-label="Refresh the registered workflows" :disabled="store.definitionsLoading" @click="store.loadDefinitions()">
          <RefreshCw :class="{ 'animate-spin': store.definitionsLoading }" />
        </Button>
      </div>
    </div>
    <Skeleton v-if="!store.definitionsLoaded && !store.definitionsFailed" class="h-32 w-full" />
    <p v-else-if="!store.definitionsLoaded" class="text-sm text-muted-foreground" role="status">The registered workflows could not be loaded. Refresh to try again.</p>
    <EmptyState
      v-else-if="visibleDefinitions.length === 0"
      :icon="GitBranch"
      :title="filtering ? 'No registered workflow matches' : 'No workflow is registered'"
      :description="filtering ? 'Try part of another name or clear the team/worker filter.' : 'A workflow worker registers its definitions when it starts. Start a worker, then refresh.'"
    />
    <div v-else class="rounded-lg border bg-card">
      <ul class="max-h-[28rem] divide-y overflow-y-auto" aria-label="Registered workflows" data-testid="registered-list">
        <li v-for="d in visibleDefinitions" :key="d.name" class="flex items-center justify-between gap-2 px-3 py-1.5" data-testid="registered-workflow">
          <span class="truncate font-mono text-sm" :title="d.name">{{ d.name }}</span>
          <Button size="sm" variant="outline" :disabled="!canOperate" :title="operatorTitle" :aria-label="`Start ${d.name}`" @click="emit('start', d.name)">Start</Button>
        </li>
      </ul>
      <div v-if="store.definitionsCursor || store.definitionsTruncated" class="flex items-center justify-between gap-2 border-t px-3 py-1.5 text-xs text-muted-foreground">
        <span data-testid="registered-showing">Showing {{ count(visibleDefinitions.length) }} of {{ count(visibleTotal) }}<template v-if="store.definitionsTruncated">. The server lists only the first names it found: filter to find the others.</template></span>
        <Button v-if="store.definitionsCursor" size="sm" variant="outline" :disabled="store.definitionsLoading" @click="store.loadDefinitions(false)">Load more</Button>
      </div>
    </div>
    <p v-if="store.definitionsLoaded && store.definitionsFailed" class="text-xs text-warning" role="status">Showing the last list: refreshing it failed.</p>
  </section>
</template>
