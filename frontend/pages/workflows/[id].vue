<script setup lang="ts">
import { ArrowLeft, ScrollText } from 'lucide-vue-next'
import { toast } from 'vue-sonner'
import { formatDateTime, shortId } from '~/utils/format'

const route = useRoute()
const store = useWorkflowStore()
const id = computed(() => String(route.params.id)) // vue-router has already decoded it
useHead(() => ({ title: `${shortId(id.value, 12)} · Workflows · JoobQ Console` }))

onMounted(() => store.open(id.value))
onBeforeUnmount(() => store.close())
watch(id, (next) => store.open(next))

const view = computed(() => store.view)
const historyOpen = ref(false)
const stepBusy = ref(false)
const stepIsOpen = computed(() => store.isOpen)

async function retry(stepId: string) {
  stepBusy.value = true
  try {
    await store.retryStep(id.value, stepId)
    toast.success(`Retrying ${stepId}`)
  } catch (e) {
    toast.error(`Could not retry ${stepId}`, { description: e instanceof Error ? e.message : undefined })
  } finally {
    stepBusy.value = false
  }
}
</script>

<template>
  <NuxtLink to="/workflows" class="inline-flex items-center gap-1 text-sm text-muted-foreground hover:text-foreground"><ArrowLeft class="size-4" /> Workflows</NuxtLink>

  <EmptyState v-if="store.detailError" title="Could not load this workflow" :description="store.detailError">
    <Button variant="outline" @click="store.open(id)">Try again</Button>
  </EmptyState>

  <div v-else-if="!view" class="space-y-4"><Skeleton class="h-10 w-72" /><Skeleton class="h-[28rem]" /></div>

  <template v-else>
    <PageHeader :title="view.name" :description="`${view.id} · started ${formatDateTime(view.started_at)}`">
      <StatusBadge :status="view.status" />
      <Badge v-if="view.cancel_requested && stepIsOpen" variant="warning">cancelling</Badge>
      <Badge v-if="view.compensating" variant="compensated">compensating</Badge>
      <Button variant="outline" size="sm" @click="historyOpen = true"><ScrollText /> History ({{ store.events.length }})</Button>
    </PageHeader>

    <div v-if="view.failure" class="rounded-lg border border-danger/40 bg-danger/10 px-4 py-3 text-sm" role="alert">
      <span class="font-medium text-danger">{{ view.failure.type }}</span>: {{ view.failure.message }}
    </div>

    <WorkflowActions :workflow="view" :open="stepIsOpen && store.live" />
    <WorkflowGraph :steps="view.steps" :compensations="view.compensations" :selected-id="store.selectedStepId" @select="(sid: string) => (store.selectedStepId = sid)" />
    <TimeScrubber v-model="store.scrubSeq" :max="store.maxSeq" />
    <p v-if="!store.live" class="text-sm text-warning" role="status">Viewing the past: the workflow as it was after event {{ store.scrubSeq }}. Actions are disabled until you return to live.</p>

    <section class="grid gap-4 lg:grid-cols-2">
      <StepPanel v-if="store.selectedStep" :step="store.selectedStep" :can-retry="stepIsOpen && store.live" :busy="stepBusy" @retry="retry(store.selectedStep!.id)" />
      <EmptyState v-else title="Select a step" description="Click a node in the graph to see its input, output and errors." />
      <Card v-if="view.output != null"><CardHeader><CardTitle>Result</CardTitle></CardHeader><CardContent><JsonViewer :value="view.output" /></CardContent></Card>
      <Card v-else><CardHeader><CardTitle>Input</CardTitle></CardHeader><CardContent><JsonViewer :value="view.input" /></CardContent></Card>
    </section>

    <Sheet v-model:open="historyOpen">
      <SheetContent class="overflow-hidden p-0">
        <SheetHeader class="border-b p-4 pr-12"><SheetTitle>Event history</SheetTitle><SheetDescription>Click an event to see the workflow as of that moment.</SheetDescription></SheetHeader>
        <ScrollArea class="flex-1 px-6 pb-6">
          <div class="flex items-center justify-between py-3 text-xs text-muted-foreground">
            <span>{{ store.selectedStepId ? `Filtered to ${store.selectedStepId}` : 'All events' }}</span>
            <Button v-if="store.selectedStepId" variant="ghost" size="sm" @click="store.selectedStepId = null">Clear filter</Button>
          </div>
          <HistoryTimeline :events="store.events" :active-seq="store.live ? null : store.scrubSeq" :step-filter="store.selectedStepId" @select="(seq: number) => (store.scrubSeq = seq)" />
        </ScrollArea>
      </SheetContent>
    </Sheet>
  </template>
</template>
