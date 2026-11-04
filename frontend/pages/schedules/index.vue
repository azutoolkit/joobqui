<script setup lang="ts">
import { CalendarClock, Pause, Play, Zap } from 'lucide-vue-next'
import { toast } from 'vue-sonner'
import type { Schedule } from '~/types/schedule'
import { toastFailure } from '~/utils/errors'
import { formatRelative } from '~/utils/format'
import { formatInZone, nextRunAt, scheduleState } from '~/utils/schedule'

useHead({ title: 'Schedules · JoobQ Console' })
const store = useScheduleStore()
const ns = useNamespaceFilter()
const { supports } = useCapabilities()
const { canOperate, operatorTitle } = useRole()
const now = useClock()
onMounted(() => store.load())

const visibleSchedules = computed(() => store.list.filter((s) => ns.matchesSchedule(s)))

const description = computed(() => {
  const paused = visibleSchedules.value.filter((s) => s.paused).length
  return `${visibleSchedules.value.length} configured${paused > 0 ? `, ${paused} paused` : ''}${ns.isFiltered.value ? ` (filtered from ${store.list.length})` : ''}`
})

async function toggle(schedule: Schedule) {
  try {
    await store.setPaused(schedule.id, !schedule.paused)
    toast.success(schedule.paused ? `${schedule.name} resumed` : `${schedule.name} paused`)
  } catch (e) {
    toastFailure(`Could not ${schedule.paused ? 'resume' : 'pause'} ${schedule.name}`, e)
  }
}

async function runNow(schedule: Schedule) {
  try {
    const result = await store.runNow(schedule.id)
    toast.success(`${schedule.name} queued`, { description: `Job ${result.job_id} on ${result.queue}` })
  } catch (e) {
    toastFailure(`Could not run ${schedule.name}`, e)
  }
}

const nextText = (s: Schedule) => {
  const at = nextRunAt(s)
  return at === null ? '' : formatRelative(at, now.value)
}
</script>

<template>
  <PageHeader title="Schedules" :description="description" />
  <UnsupportedState v-if="!supports('schedules')" feature="schedules" />
  <template v-else>
    <p v-if="store.error" class="rounded-lg border border-danger/40 bg-danger/10 px-4 py-3 text-sm text-danger" role="alert">{{ store.error }}</p>
    <Skeleton v-if="!store.loaded" class="h-60" />
    <EmptyState
      v-else-if="visibleSchedules.length === 0"
      :icon="CalendarClock"
      :title="ns.isFiltered.value ? 'No schedules match the active filter' : 'No schedules configured'"
      :description="ns.isFiltered.value ? 'Clear the team or worker filter to see all schedules.' : 'Add a schedulers section to the JoobQ configuration file (cron_jobs or recurring_jobs) and restart the workers; the schedules show up here.'"
    />
    <div v-else class="rounded-xl border">
      <Table>
        <TableHeader>
          <TableRow>
            <TableHead>Schedule</TableHead>
            <TableHead>Queue</TableHead>
            <TableHead>Next runs</TableHead>
            <TableHead>Last run</TableHead>
            <TableHead>Status</TableHead>
            <TableHead class="text-right">Actions</TableHead>
          </TableRow>
        </TableHeader>
        <TableBody>
          <TableRow v-for="s in visibleSchedules" :key="s.id" :data-testid="`schedule-${s.id}`">
            <TableCell class="align-top">
              <div class="font-medium">{{ s.name }}</div>
              <div class="font-mono text-xs text-muted-foreground">{{ s.expression }}<template v-if="s.kind === 'cron'"> · {{ s.timezone }}</template></div>
            </TableCell>
            <TableCell class="align-top">
              <Badge v-if="s.queue" variant="muted">{{ s.queue }}</Badge>
              <span v-else class="text-muted-foreground">—</span>
            </TableCell>
            <TableCell class="align-top text-sm">
              <template v-if="s.next_runs.length">
                <div class="tabular-nums" :class="s.paused && 'text-muted-foreground line-through'">{{ formatInZone(s.next_runs[0]!, s.timezone) }}</div>
                <div class="text-xs text-muted-foreground">{{ s.paused ? 'skipped while paused' : nextText(s) }}</div>
                <ul class="mt-1 space-y-0.5 text-xs text-muted-foreground tabular-nums" :aria-label="`Following runs of ${s.name}`">
                  <li v-for="run in s.next_runs.slice(1, 3)" :key="run">{{ formatInZone(run, s.timezone) }}</li>
                </ul>
              </template>
              <span v-else class="text-muted-foreground">—</span>
            </TableCell>
            <TableCell class="align-top text-sm">
              <template v-if="s.last_run">
                <div class="tabular-nums">{{ formatRelative(Date.parse(s.last_run.at), now) }}</div>
                <div class="text-xs text-muted-foreground">{{ s.last_run.trigger === 'manual' ? `run now by ${s.last_run.by ?? 'someone'}` : 'on schedule' }}</div>
              </template>
              <span v-else class="text-muted-foreground">never</span>
            </TableCell>
            <TableCell class="align-top">
              <StatusBadge v-if="scheduleState(s) === 'paused'" status="paused" />
              <template v-else-if="scheduleState(s) === 'problem'">
                <StatusBadge status="failed" />
                <p class="mt-1 max-w-64 text-xs text-danger" role="alert">{{ s.problem }}</p>
              </template>
              <StatusBadge v-else status="scheduled" />
              <p v-if="s.paused_by" class="mt-1 text-xs text-muted-foreground">by {{ s.paused_by.by }}</p>
            </TableCell>
            <TableCell class="align-top">
              <div class="flex justify-end gap-2">
                <Button size="sm" variant="outline" :disabled="!canOperate || store.busy.has(s.id) || !!s.problem" :title="operatorTitle" @click="runNow(s)"><Zap /> Run now</Button>
                <Button size="sm" variant="outline" :disabled="!canOperate || store.busy.has(s.id)" :title="operatorTitle" @click="toggle(s)">
                  <component :is="s.paused ? Play : Pause" /> {{ s.paused ? 'Resume' : 'Pause' }}
                </Button>
              </div>
            </TableCell>
          </TableRow>
        </TableBody>
      </Table>
    </div>
  </template>
</template>
