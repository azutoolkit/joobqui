<script setup lang="ts">
import { AlertTriangle, CalendarClock, CheckCircle2, History, Pause, Pencil, Play, Plus, Trash2, Zap } from 'lucide-vue-next'
import { toast } from 'vue-sonner'
import type { OverlapPolicy, WorkflowSchedule } from '~/types/workflowFeatures'
import { timeToRfc3339 } from '~/utils/attributes'
import { toastFailure } from '~/utils/errors'
import { formatRelative } from '~/utils/format'
import { describeTiming, formatZoned, OUTCOME, OVERLAP, OVERLAP_POLICIES, schedulerBanner, statusTone, validateBackfill } from '~/utils/workflowSchedule'

useHead({ title: 'Workflow schedules · JoobQ Console' })
const store = useWorkflowScheduleStore()
const attrs = useWorkflowAttributeStore()
const ns = useNamespaceFilter()
const { supports } = useCapabilities()
const { canOperate, operatorTitle, isAdmin } = useRole()
const router = useRouter()
const route = useRoute()
const now = useClock()

onMounted(() => {
  if (!supports('workflow_schedules')) return
  void store.load()
  if (supports('search_attributes')) void attrs.load()
})
// The scheduler is the thing that makes schedules fire, so its state is asked again now and then.
useIntervalFn(() => supports('workflow_schedules') && void store.refreshScheduler(), 15_000)

const visibleSchedules = computed(() => store.list.filter((s) => ns.matchesWorkflowName(s.workflow)))
const banner = computed(() => schedulerBanner(store.scheduler, store.activeCount))
const description = computed(() => {
  const paused = visibleSchedules.value.filter((s) => s.status === 'paused').length
  return `${visibleSchedules.value.length} ${visibleSchedules.value.length === 1 ? 'schedule' : 'schedules'}${paused > 0 ? `, ${paused} paused` : ''}${ns.isFiltered.value ? ` (filtered from ${store.list.length})` : ''}. They start workflow runs; they are not the job schedules of Schedules.`
})
const adminTitle = computed(() => (isAdmin.value ? undefined : 'Needs the admin role'))
const highlighted = computed(() => String(route.query.id ?? ''))

// ---- create, edit -------------------------------------------------------------------------------------------------
const formOpen = ref(false)
const editing = ref<WorkflowSchedule | null>(null)
const openForm = (s: WorkflowSchedule | null) => {
  editing.value = s
  formOpen.value = true
}

// ---- pause, resume ----------------------------------------------------------------------------------------------------
async function toggle(s: WorkflowSchedule) {
  const pausing = s.status === 'active'
  try {
    await store.setPaused(s.id, pausing)
    toast.success(pausing ? `${s.id} paused` : `${s.id} resumed`, { description: pausing ? 'Fire times during the pause are not run.' : 'It continues from now; the pause is not made up.' })
  } catch (e) {
    toastFailure(`Could not ${pausing ? 'pause' : 'resume'} ${s.id}`, e)
  }
}

// ---- trigger -----------------------------------------------------------------------------------------------------------------
/** Why trigger and backfill are off for a schedule that is switched off. */
const offTitle = (s: WorkflowSchedule) => (s.status === 'paused' ? 'Resume the schedule first: a paused schedule starts nothing' : s.status === 'completed' ? 'This schedule has completed' : undefined)
const BACKFILL_POLICIES = OVERLAP_POLICIES.filter((o) => o !== 'cancel_previous') // a backfill must not cancel live runs
const triggering = ref<WorkflowSchedule | null>(null)
const triggerOverlap = ref<OverlapPolicy>('skip')
const busy = ref(false)
function openTrigger(s: WorkflowSchedule) {
  triggering.value = s
  triggerOverlap.value = s.overlap
}
async function trigger() {
  const s = triggering.value
  if (!s) return
  busy.value = true
  try {
    const result = await store.trigger(s.id, triggerOverlap.value)
    triggering.value = null
    if (result.outcome === 'started') {
      const id = result.workflow_id
      toast.success(`Started a run of ${s.workflow}`, id ? { action: { label: 'Open the run', onClick: () => void router.push(`/workflows/${encodeURIComponent(id)}`) } } : undefined)
    } else toast.warning(result.outcome === 'skipped' ? 'Skipped: a run is still open' : 'Buffered: it starts when the open run ends', { description: `Overlap policy: ${OVERLAP[triggerOverlap.value].label}.` })
  } catch (e) {
    toastFailure('Could not trigger the schedule', e)
  } finally {
    busy.value = false
  }
}

// ---- backfill -------------------------------------------------------------------------------------------------------------------
const backfilling = ref<WorkflowSchedule | null>(null)
const bfFrom = ref('')
const bfTo = ref('')
const bfOverlap = ref<OverlapPolicy>('allow_all')
const bfTouched = ref(false)
const bfProblem = computed(() => validateBackfill(bfFrom.value, bfTo.value, now.value))
function openBackfill(s: WorkflowSchedule) {
  backfilling.value = s
  bfFrom.value = bfTo.value = ''
  bfOverlap.value = 'allow_all'
  bfTouched.value = false
}
async function backfill() {
  const s = backfilling.value
  bfTouched.value = true
  if (!s || bfProblem.value) return
  busy.value = true
  try {
    const result = await store.backfill(s.id, { from: timeToRfc3339(bfFrom.value), to: timeToRfc3339(bfTo.value), overlap: bfOverlap.value })
    backfilling.value = null
    const parts = [result.existing ? `${result.existing} already had a run` : '', result.skipped ? `${result.skipped} left out by the overlap policy` : ''].filter(Boolean)
    const none = result.count === 0 && parts.length === 0 ? 'No fire times in that range.' : ''
    ;(result.count === 0 ? toast.warning : toast.success)(`Backfilled ${result.count} ${result.count === 1 ? 'run' : 'runs'}`, { description: [parts.join(', '), none].filter(Boolean).join('. ') || undefined })
  } catch (e) {
    toastFailure('Could not backfill', e)
  } finally {
    busy.value = false
  }
}

// ---- delete ------------------------------------------------------------------------------------------------------------------------
const deleting = ref<WorkflowSchedule | null>(null)
async function remove() {
  const s = deleting.value
  if (!s) return
  try {
    await store.remove(s.id)
    toast.success(`Deleted ${s.id}`, { description: 'Runs it already started keep going.' })
  } catch (e) {
    toastFailure(`Could not delete ${s.id}`, e)
  } finally {
    deleting.value = null
  }
}

const runLink = (id: string) => `/workflows/${encodeURIComponent(id)}`
</script>

<template>
  <PageHeader title="Workflow schedules" :description="supports('workflow_schedules') ? description : undefined">
    <Button v-if="supports('workflow_schedules')" :disabled="!isAdmin" :title="adminTitle" @click="openForm(null)"><Plus /> New schedule</Button>
  </PageHeader>

  <EmptyState
    v-if="!supports('workflow_schedules')"
    :icon="CalendarClock"
    title="Workflow schedules are not available on this server"
    description="The connected backend does not report workflow_schedules. It needs the joobq-pro workflow engine with schedules; upgrade joobqui and joobq-pro, or switch the console to mock mode."
  />
  <template v-else>
    <div
      class="flex items-start gap-3 rounded-lg border px-4 py-3 text-sm"
      :class="banner.tone === 'warning' ? 'border-warning/40 bg-warning/10' : banner.tone === 'ok' ? 'border-success/30 bg-success/5' : 'bg-muted/40'"
      :role="banner.tone === 'warning' ? 'alert' : 'status'"
      data-testid="scheduler-banner"
      :data-tone="banner.tone"
    >
      <component :is="banner.tone === 'warning' ? AlertTriangle : CheckCircle2" class="mt-0.5 size-4 shrink-0" :class="banner.tone === 'warning' ? 'text-warning' : 'text-success'" aria-hidden="true" />
      <div>
        <p class="font-medium">{{ banner.title }}</p>
        <p class="text-muted-foreground">{{ banner.detail }}</p>
      </div>
    </div>

    <p v-if="store.error" class="rounded-lg border border-danger/40 bg-danger/10 px-4 py-3 text-sm text-danger" role="alert">{{ store.error }}</p>
    <Skeleton v-if="!store.loaded" class="h-60" />
    <EmptyState v-else-if="visibleSchedules.length === 0" :icon="CalendarClock" :title="ns.isFiltered.value ? 'No workflow schedules match the active filter' : 'No workflow schedules'" :description="ns.isFiltered.value ? 'Clear the team or worker filter to see all workflow schedules.' : 'A schedule starts a workflow on a cron expression or at an interval. An admin can create one.'">
      <Button :disabled="!isAdmin" :title="adminTitle" @click="openForm(null)"><Plus /> New schedule</Button>
    </EmptyState>
    <div v-else class="rounded-lg border">
      <Table>
        <TableHeader>
          <TableRow>
            <TableHead>Schedule</TableHead>
            <TableHead>Status</TableHead>
            <TableHead>Next runs</TableHead>
            <TableHead>Last outcome</TableHead>
            <TableHead>Counters</TableHead>
            <TableHead class="text-right">Actions</TableHead>
          </TableRow>
        </TableHeader>
        <TableBody>
          <TableRow v-for="s in visibleSchedules" :key="s.id" :data-testid="`wschedule-${s.id}`" :class="highlighted === s.id && 'bg-accent/50'">
            <TableCell class="min-w-52 align-top">
              <div class="font-medium">{{ s.id }}</div>
              <div class="text-xs text-muted-foreground">starts <span class="font-mono">{{ s.workflow }}</span></div>
              <div class="font-mono text-xs text-muted-foreground">{{ describeTiming(s) }}</div>
              <div class="mt-1 text-xs text-muted-foreground">overlap: {{ OVERLAP[s.overlap].label.toLowerCase() }}<template v-if="s.max_runs"> · max {{ s.max_runs }} runs</template></div>
              <p v-if="s.note" class="mt-1 max-w-64 text-xs italic text-muted-foreground">{{ s.note }}</p>
              <AttributeChips v-if="Object.keys(s.search_attributes).length" class="mt-1" :attributes="s.search_attributes" />
            </TableCell>
            <TableCell class="align-top"><Badge :variant="statusTone(s)" :data-testid="`wstatus-${s.id}`">{{ s.status }}</Badge></TableCell>
            <TableCell class="min-w-44 align-top text-sm">
              <template v-if="s.upcoming.length">
                <div class="whitespace-nowrap tabular-nums" :title="`In ${s.timezone}`">{{ formatZoned(s.upcoming[0]!, s.timezone) }}</div>
                <div class="text-xs text-muted-foreground">{{ formatRelative(s.upcoming[0]!, now) }}</div>
                <ul class="mt-1 space-y-0.5 text-xs text-muted-foreground tabular-nums" :aria-label="`Following runs of ${s.id}`">
                  <li v-for="t in s.upcoming.slice(1, 3)" :key="t" class="whitespace-nowrap">{{ formatZoned(t, s.timezone) }}</li>
                </ul>
              </template>
              <span v-else class="text-muted-foreground">{{ s.status === 'paused' ? 'none while paused' : s.status === 'completed' ? 'finished' : '—' }}</span>
            </TableCell>
            <TableCell class="min-w-44 align-top text-sm">
              <template v-if="s.last_outcome">
                <Badge :variant="OUTCOME[s.last_outcome].tone">{{ OUTCOME[s.last_outcome].label }}</Badge>
                <div v-if="s.last_run" class="mt-1 text-xs text-muted-foreground tabular-nums" :title="formatZoned(s.last_run, s.timezone)">fire time {{ formatRelative(s.last_run, now) }}</div>
                <NuxtLink v-if="s.last_workflow_id" :to="runLink(s.last_workflow_id)" class="block max-w-44 truncate font-mono text-xs underline-offset-2 hover:underline" :title="s.last_workflow_id">{{ s.last_workflow_id }}</NuxtLink>
                <NuxtLink v-if="s.running_workflow_id" :to="runLink(s.running_workflow_id)" class="mt-1 block text-xs text-active underline-offset-2 hover:underline">a run is open</NuxtLink>
              </template>
              <span v-else class="text-muted-foreground">never</span>
            </TableCell>
            <TableCell class="min-w-28 align-top text-xs tabular-nums">
              <dl class="grid grid-cols-[auto_auto] gap-x-3">
                <dt class="text-muted-foreground">started</dt><dd class="text-right">{{ s.runs }}</dd>
                <dt class="text-muted-foreground">skipped</dt><dd class="text-right">{{ s.skipped }}</dd>
                <dt class="text-muted-foreground">missed</dt><dd class="text-right" :class="s.missed > 0 && 'text-warning'">{{ s.missed }}</dd>
                <template v-if="s.buffered !== null"><dt class="text-muted-foreground">buffered</dt><dd class="text-right">1</dd></template>
              </dl>
            </TableCell>
            <TableCell class="min-w-40 align-top">
              <div class="flex flex-wrap justify-end gap-1.5">
                <Button size="sm" variant="outline" :disabled="!canOperate || store.busy.has(s.id) || s.status !== 'active'" :title="operatorTitle ?? offTitle(s) ?? 'Trigger now'" :aria-label="`Trigger ${s.id} now`" @click="openTrigger(s)"><Zap /> <span class="hidden 2xl:inline">Trigger</span></Button>
                <Button size="sm" variant="outline" :disabled="!canOperate || store.busy.has(s.id) || s.status === 'completed'" :title="operatorTitle ?? (s.status === 'paused' ? 'Resume' : 'Pause')" :aria-label="`${s.status === 'paused' ? 'Resume' : 'Pause'} ${s.id}`" @click="toggle(s)"><component :is="s.status === 'paused' ? Play : Pause" /> <span class="hidden 2xl:inline">{{ s.status === 'paused' ? 'Resume' : 'Pause' }}</span></Button>
                <Button size="sm" variant="outline" :disabled="!canOperate || store.busy.has(s.id) || s.status !== 'active'" :title="operatorTitle ?? offTitle(s) ?? 'Backfill'" :aria-label="`Backfill ${s.id}`" @click="openBackfill(s)"><History /> <span class="hidden 2xl:inline">Backfill</span></Button>
                <Button size="sm" variant="outline" :disabled="!isAdmin || store.busy.has(s.id)" :title="adminTitle ?? 'Edit'" :aria-label="`Edit ${s.id}`" @click="openForm(s)"><Pencil /> <span class="hidden 2xl:inline">Edit</span></Button>
                <Button size="sm" variant="ghost" :disabled="!isAdmin || store.busy.has(s.id)" :title="adminTitle" :aria-label="`Delete ${s.id}`" @click="deleting = s"><Trash2 /></Button>
              </div>
            </TableCell>
          </TableRow>
        </TableBody>
      </Table>
    </div>
  </template>

  <ScheduleFormDialog v-model:open="formOpen" :schedule="editing" />

  <Dialog :open="!!triggering" @update:open="(v) => !v && (triggering = null)">
    <DialogContent>
      <DialogHeader><DialogTitle>Trigger {{ triggering?.id }} now</DialogTitle><DialogDescription>Starts a run of {{ triggering?.workflow }} at once, obeying the overlap policy. The next scheduled fire time does not move.</DialogDescription></DialogHeader>
      <form class="grid gap-4" @submit.prevent="trigger">
        <div class="grid gap-1.5">
          <Label for="trg-overlap">Overlap policy</Label>
          <Select v-model="triggerOverlap">
            <SelectTrigger id="trg-overlap"><SelectValue /></SelectTrigger>
            <SelectContent><SelectItem v-for="o in OVERLAP_POLICIES" :key="o" :value="o">{{ OVERLAP[o].label }}</SelectItem></SelectContent>
          </Select>
          <p class="text-xs text-muted-foreground">{{ OVERLAP[triggerOverlap].help }}</p>
        </div>
        <DialogFooter><Button type="submit" :disabled="busy">Trigger</Button></DialogFooter>
      </form>
    </DialogContent>
  </Dialog>

  <Dialog :open="!!backfilling" @update:open="(v) => !v && (backfilling = null)">
    <DialogContent>
      <DialogHeader><DialogTitle>Backfill {{ backfilling?.id }}</DialogTitle><DialogDescription>Starts a run for each fire time in the range, ends included. Runs that already exist are not started again, and cancelling live runs is not offered. At most 366 days and 1000 fire times.</DialogDescription></DialogHeader>
      <form class="grid gap-4" @submit.prevent="backfill">
        <div class="grid gap-3 sm:grid-cols-2">
          <div class="grid gap-1.5"><Label for="bf-from">From</Label><Input id="bf-from" v-model="bfFrom" placeholder="2026-10-01" autocomplete="off" /></div>
          <div class="grid gap-1.5"><Label for="bf-to">To</Label><Input id="bf-to" v-model="bfTo" placeholder="2026-10-07T23:59Z" autocomplete="off" :aria-invalid="bfTouched && !!bfProblem" :aria-describedby="bfTouched && bfProblem ? 'bf-error' : undefined" /></div>
        </div>
        <p v-if="bfTouched && bfProblem" id="bf-error" class="text-xs text-danger" role="alert">{{ bfProblem }}</p>
        <p v-else class="text-xs text-muted-foreground">Dates without an offset are read as UTC. The end may not be in the future.</p>
        <div class="grid gap-1.5">
          <Label for="bf-overlap">Overlap policy</Label>
          <Select v-model="bfOverlap">
            <SelectTrigger id="bf-overlap"><SelectValue /></SelectTrigger>
            <SelectContent><SelectItem v-for="o in BACKFILL_POLICIES" :key="o" :value="o">{{ OVERLAP[o].label }}</SelectItem></SelectContent>
          </Select>
        </div>
        <DialogFooter><Button type="submit" :disabled="busy">Backfill</Button></DialogFooter>
      </form>
    </DialogContent>
  </Dialog>

  <AlertDialog :open="!!deleting" @update:open="(v) => !v && (deleting = null)">
    <AlertDialogContent>
      <AlertDialogHeader>
        <AlertDialogTitle>Delete {{ deleting?.id }}?</AlertDialogTitle>
        <AlertDialogDescription>It stops starting runs of {{ deleting?.workflow }} for good. Runs it already started are left alone. This cannot be undone.</AlertDialogDescription>
      </AlertDialogHeader>
      <AlertDialogFooter>
        <AlertDialogCancel>Keep it</AlertDialogCancel>
        <AlertDialogAction @click="remove">Delete schedule</AlertDialogAction>
      </AlertDialogFooter>
    </AlertDialogContent>
  </AlertDialog>
</template>
