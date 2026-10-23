<script setup lang="ts">
import { ChevronLeft, ChevronRight, Link2 } from 'lucide-vue-next'
import type { WorkflowDetail } from '~/types/workflow'
import type { RunChain } from '~/types/workflowFeatures'
import { formatDateTime, formatDuration } from '~/utils/format'
import { CONTINUED_EXPLANATION, nextRun, previousRun, runPosition } from '~/utils/workflowLifecycle'

/** Where this run sits in its continue-as-new chain: "Run 2 of 3", the neighbours, and the whole chain. */
const props = defineProps<{ workflow: WorkflowDetail; chain: RunChain }>()
const now = useClock()

const position = computed(() => runPosition(props.workflow.run, props.chain.items))
const previous = computed(() => previousRun(props.chain.items, props.workflow.id))
const next = computed(() => nextRun(props.chain.items, props.workflow.id))
const link = (id: string) => `/workflows/${encodeURIComponent(id)}`
const continued = computed(() => props.workflow.status === 'continued_as_new')
</script>

<template>
  <section class="space-y-3 rounded-xl border p-3" aria-label="Runs of this workflow" data-testid="runs-chain">
    <div class="flex flex-wrap items-center gap-2">
      <Link2 class="size-4 text-muted-foreground" aria-hidden="true" />
      <span class="text-sm font-medium" data-testid="run-position">{{ position }}</span>
      <StatusBadge :status="workflow.status" />
      <div class="ml-auto flex items-center gap-1">
        <Button v-if="previous" as-child variant="outline" size="sm"><NuxtLink :to="link(previous.id)" :aria-label="`Previous run, run ${previous.run}`"><ChevronLeft /> Previous run</NuxtLink></Button>
        <Button v-else variant="outline" size="sm" disabled><ChevronLeft /> Previous run</Button>
        <Button v-if="next" as-child variant="outline" size="sm"><NuxtLink :to="link(next.id)" :aria-label="`Next run, run ${next.run}`">Next run <ChevronRight /></NuxtLink></Button>
        <Button v-else variant="outline" size="sm" disabled>Next run <ChevronRight /></Button>
      </div>
    </div>
    <p v-if="continued" class="text-sm text-muted-foreground" role="status">
      This run closed by continuing as a new run.
      <NuxtLink v-if="workflow.continued_to" :to="link(workflow.continued_to)" class="font-medium text-foreground underline underline-offset-2">Go to {{ workflow.continued_to }}</NuxtLink>
    </p>
    <ol class="grid gap-1 text-xs" aria-label="All runs, oldest first">
      <li v-for="r in chain.items" :key="r.id" class="flex flex-wrap items-center gap-2 rounded-md border px-2 py-1" :class="r.id === workflow.id ? 'border-primary/60' : 'border-transparent'">
        <span class="w-14 font-medium tabular-nums">Run {{ r.run }}</span>
        <StatusBadge :status="r.status" />
        <NuxtLink v-if="r.id !== workflow.id" :to="link(r.id)" class="truncate font-mono underline-offset-2 hover:underline">{{ r.id }}</NuxtLink>
        <span v-else class="truncate font-mono" aria-current="true">{{ r.id }}</span>
        <span class="ml-auto text-muted-foreground">{{ formatDateTime(r.started_at) }} · {{ formatDuration((r.closed_at ?? now) - r.started_at) }}</span>
      </li>
    </ol>
    <p v-if="chain.truncated" class="text-xs text-muted-foreground">Only the newest 200 runs are listed.</p>
    <p v-if="continued" class="sr-only">{{ CONTINUED_EXPLANATION }}</p>
  </section>
</template>
