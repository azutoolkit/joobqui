<script setup lang="ts">
import { ArrowLeft, Radio } from 'lucide-vue-next'
import { toast } from 'vue-sonner'
import { buildTimeline } from '~/utils/timeline'
import { formatDateTime, formatDuration, shortId } from '~/utils/format'

const route = useRoute()
const router = useRouter()
const store = useWorkflowStore()
const attrStore = useWorkflowAttributeStore()
const { supports } = useCapabilities()
const stream = useWorkflowStream()
const now = useClock()
const id = computed(() => String(route.params.id)) // vue-router has already decoded it
useHead(() => ({ title: `${shortId(id.value, 12)} · Workflows · JoobQ Console` }))

store.chainEnabled = supports('continue_as_new')
watch(() => supports('continue_as_new'), (on) => (store.chainEnabled = on))
onMounted(() => {
  if (supports('search_attributes')) void attrStore.load(true)
  return store.open(id.value)
})
onBeforeUnmount(() => store.close())
watch(id, (next) => {
  drawer.value = false // belonged to the previous workflow
  visited.value = new Set([tab.value])
  void store.open(next)
})

const view = computed(() => store.view)
const stepIsOpen = computed(() => store.isOpen)
const stepBusy = ref(false)

// ---- tabs (kept in the URL so a view can be shared) ---------------------------------------------------
const TABS = ['graph', 'steps', 'timeline', 'history', 'payloads', 'updates', 'versions'] as const
const tabEnabled = (t: (typeof TABS)[number]) => (t === 'updates' ? supports('workflow_updates') : t === 'versions' ? supports('workflow_versioning') : true)
const tab = ref<(typeof TABS)[number]>(TABS.find((t) => t === route.query.tab && tabEnabled(t)) ?? 'graph')
// Graph and timeline stay mounted once visited, so their zoom, pan and scroll survive a tab switch.
const visited = ref(new Set<string>([tab.value]))
watch(tab, (t) => (visited.value = new Set(visited.value).add(t)))
watch(tab, (t) => router.replace({ query: { ...route.query, tab: t === 'graph' ? undefined : t } }))

// ---- timeline follows the scrubber, so the past can be inspected too -----------------------------------
const included = computed(() => (store.live ? store.events : store.events.filter((e) => e.seq <= (store.scrubSeq ?? 0))))
/** "Now" for durations: the wall clock when live, the last included event when looking at the past. */
const asOf = computed(() => (store.live ? now.value : (included.value[included.value.length - 1]?.ts ?? view.value?.started_at ?? now.value)))
const timeline = computed(() => buildTimeline(included.value, asOf.value))

// ---- step drawer -----------------------------------------------------------------------------------------
const drawer = ref(false)
function selectStep(stepId: string) {
  store.selectedStepId = stepId
  drawer.value = true
}
const stepEvents = computed(() => store.events.filter((e) => e.step_id === store.selectedStepId))

const { canOperate } = useRole()
const refreshQuietly = () => void store.open(id.value, true)
async function retry(stepId: string) {
  if (!canOperate.value) return
  stepBusy.value = true
  try {
    await store.retryStep(id.value, stepId)
    toast.success(`Retrying ${stepId}`)
  } catch (e) {
    toastFailure(`Could not retry ${stepId}`, e)
  } finally {
    stepBusy.value = false
  }
}

// ---- keyboard: R refresh, S signal, Shift+R retry the selected failed step, Esc closes the drawer ----
const actions = ref<{ openSignal: () => unknown } | null>(null)
const refresh = async () => ((await store.open(id.value, true)) ? toast.success('Refreshed') : toast.error('Could not refresh'))
useEventListener('keydown', (e: KeyboardEvent) => {
  const target = e.target as HTMLElement | null
  const typing = !!target && (target.isContentEditable || ['INPUT', 'TEXTAREA', 'SELECT'].includes(target.tagName))
  // The step drawer is a dialog too, but Shift+R is meant to work from it, on a step the user can see.
  const blockedByDialog = !!document.querySelector('[role=alertdialog]') || (!!document.querySelector('[role=dialog]') && !drawer.value)
  if (e.repeat || typing || blockedByDialog || e.metaKey || e.ctrlKey || e.altKey) return
  const key = e.key.toLowerCase()
  if (key === 'r' && e.shiftKey) {
    const step = store.selectedStep
    if (!drawer.value || step?.status !== 'failed' || !stepIsOpen.value || !store.live) return
    void retry(step.id)
  } else if (key === 's' && !e.shiftKey && !drawer.value) {
    if (!actions.value?.openSignal()) return
  } else if (key === 'r' && !drawer.value) void refresh()
  else return
  e.preventDefault()
})
</script>

<template>
  <NuxtLink to="/workflows" class="inline-flex items-center gap-1 text-sm text-muted-foreground hover:text-foreground"><ArrowLeft class="size-4" /> Workflows</NuxtLink>

  <EmptyState v-if="store.detailError" title="Could not load this workflow" :description="store.detailError">
    <Button variant="outline" @click="store.open(id)">Try again</Button>
  </EmptyState>

  <div v-else-if="!view" class="space-y-4"><Skeleton class="h-10 w-72" /><Skeleton class="h-[28rem]" /></div>

  <template v-else>
    <PageHeader :title="view.name">
      <StatusBadge :status="view.status" />
      <Badge v-if="view.cancel_requested && stepIsOpen" variant="warning">{{ view.cancel_trigger === 'timeout' ? 'timing out' : 'cancelling' }}</Badge>
      <Badge v-if="view.compensating" variant="compensated">compensating</Badge>
      <Badge v-if="supports('workflow_build_ids') && view.build" :variant="view.build_status?.waiting && stepIsOpen ? 'warning' : 'muted'" :title="`Pinned to build ${view.build.id}, set ${view.build.set}`" data-testid="build-badge">build {{ view.build.id }}<template v-if="view.build_status?.waiting && stepIsOpen"> · waiting</template></Badge>
      <Badge v-if="stepIsOpen" :variant="stream.following.value ? 'success' : 'muted'" :title="stream.following.value ? 'Receiving live updates' : 'Not following live updates'"><Radio />{{ stream.following.value ? 'Following' : 'Paused' }}</Badge>
    </PageHeader>
    <dl class="-mt-3 grid grid-cols-2 gap-x-6 gap-y-1 text-xs sm:grid-cols-4" data-testid="workflow-meta">
      <div class="min-w-0"><dt class="text-muted-foreground">Execution ID</dt><dd class="truncate font-mono" :title="view.id">{{ view.id }}</dd></div>
      <div class="min-w-0"><dt class="text-muted-foreground">Definition</dt><dd class="truncate font-mono" :title="view.def_hash">{{ view.def_hash.slice(0, 12) }}</dd></div>
      <div><dt class="text-muted-foreground">Started</dt><dd>{{ formatDateTime(view.started_at) }}</dd></div>
      <div><dt class="text-muted-foreground">Duration</dt><dd class="tabular-nums">{{ formatDuration((view.closed_at ?? asOf) - view.started_at) }}</dd></div>
    </dl>

    <p v-if="view.schedule?.schedule_id" class="-mt-2 text-sm text-muted-foreground" data-testid="schedule-origin">
      Started by the schedule
      <NuxtLink :to="`/workflow-schedules?id=${encodeURIComponent(view.schedule.schedule_id)}`" class="font-medium text-foreground underline underline-offset-2">{{ view.schedule.schedule_id }}</NuxtLink>
      <template v-if="view.schedule.trigger">({{ view.schedule.trigger }})</template><template v-if="typeof view.schedule.scheduled_at === 'number'"> for {{ formatDateTime(view.schedule.scheduled_at) }}</template>.
    </p>

    <RunsChain v-if="store.chain && supports('continue_as_new') && (store.chain.items.length > 1 || (view.run ?? 1) > 1)" :workflow="view" :chain="store.chain" />

    <BuildPin v-if="supports('workflow_build_ids')" :workflow="view" :open="stepIsOpen && store.live" @changed="refreshQuietly" />

    <div v-if="view.failure" class="rounded-lg border border-danger/40 bg-danger/10 px-4 py-3 text-sm" role="alert">
      <span class="font-medium text-danger">{{ view.failure.type }}</span>: {{ view.failure.message }}
    </div>

    <div class="flex flex-wrap items-center justify-between gap-2">
      <WorkflowActions ref="actions" :workflow="view" :open="stepIsOpen && store.live" />
      <p class="hidden text-xs text-muted-foreground lg:block"><kbd class="rounded border px-1">R</kbd> refresh · <kbd class="rounded border px-1">S</kbd> signal · <kbd class="rounded border px-1">⇧R</kbd> retry step · <kbd class="rounded border px-1">Esc</kbd> close</p>
    </div>

    <div v-if="supports('workflow_updates') || supports('workflow_replay') || supports('workflow_versioning') || supports('continue_as_new')">
      <WorkflowLifecycle :workflow="view" :open="stepIsOpen && store.live" @changed="refreshQuietly" />
    </div>

    <ScopesPanel v-if="supports('workflow_scopes') && view.scopes?.length" :workflow="view" :open="stepIsOpen" :live="store.live" @changed="refreshQuietly" />

    <AttributesPanel v-if="supports('search_attributes') && view.attributes" :workflow="view" :open="stepIsOpen && store.live" @changed="refreshQuietly" />

    <TimeScrubber v-model="store.scrubSeq" :max="store.maxSeq" />
    <p v-if="!store.live" class="text-sm text-warning" role="status">Viewing the past: the workflow as it was after event {{ store.scrubSeq }}. Actions are disabled until you return to live.</p>

    <Tabs v-model="tab">
      <div class="max-w-full overflow-x-auto pb-1">
        <TabsList aria-label="Workflow views">
          <TabsTrigger value="graph">Graph</TabsTrigger>
          <TabsTrigger value="steps">Steps</TabsTrigger>
          <TabsTrigger value="timeline">Timeline</TabsTrigger>
          <TabsTrigger value="history">History <Badge variant="muted" class="ml-1.5">{{ store.events.length }}</Badge></TabsTrigger>
          <TabsTrigger value="payloads">Payloads</TabsTrigger>
          <TabsTrigger v-if="supports('workflow_updates')" value="updates">Updates <Badge variant="muted" class="ml-1.5">{{ view.updates?.length ?? 0 }}</Badge></TabsTrigger>
          <TabsTrigger v-if="supports('workflow_versioning')" value="versions">Versions <Badge variant="muted" class="ml-1.5">{{ Object.keys(view.versions ?? {}).length }}</Badge></TabsTrigger>
        </TabsList>
      </div>
      <TabsContent value="graph" class="mt-4 data-[state=inactive]:hidden" force-mount>
        <GraphViewer v-if="visited.has('graph')" :steps="view.steps" :compensations="view.compensations" :selected-id="store.selectedStepId" @select="selectStep" />
      </TabsContent>
      <TabsContent value="steps" class="mt-4">
        <StepsView :workflow="view" :events="store.events" :scrub-seq="store.live ? null : store.scrubSeq" :max-seq="store.maxSeq" :selected-id="store.selectedStepId" @select="selectStep" @update:scrub-seq="(seq: number | null) => (store.scrubSeq = seq)" />
      </TabsContent>
      <TabsContent value="timeline" class="mt-4 data-[state=inactive]:hidden" force-mount>
        <TimelineViewer v-if="visited.has('timeline')" :timeline="timeline" :selected-id="store.selectedStepId" @select="selectStep" />
      </TabsContent>
      <TabsContent value="history" class="mt-4">
        <EventHistoryTable :key="id" :events="store.events" :active-seq="store.live ? null : store.scrubSeq" :step-filter="store.selectedStepId" @select="(seq: number) => (store.scrubSeq = seq)" @update:step-filter="(v: string | null) => (store.selectedStepId = v)" />
      </TabsContent>
      <TabsContent value="payloads" class="mt-4">
        <PayloadInspector :workflow="view" :step="store.selectedStep" />
      </TabsContent>
      <TabsContent v-if="supports('workflow_updates')" value="updates" class="mt-4">
        <UpdatesList :updates="view.updates ?? []" />
      </TabsContent>
      <TabsContent v-if="supports('workflow_versioning')" value="versions" class="mt-4">
        <VersionsList :versions="view.versions ?? {}" :def-hash="view.def_hash" />
      </TabsContent>
    </Tabs>

    <StepDrawer v-model:open="drawer" :step="store.selectedStep" :events="stepEvents" :can-retry="stepIsOpen && store.live" :busy="stepBusy" :active-seq="store.live ? null : store.scrubSeq" @retry="retry(store.selectedStep!.id)" @select="(seq: number) => (store.scrubSeq = seq)" />
  </template>
</template>
