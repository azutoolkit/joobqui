<script setup lang="ts">
import { Minus, Plus } from 'lucide-vue-next'
import type { Segment, Timeline } from '~/utils/timeline'
import { axisTicks } from '~/utils/timeline'
import { formatDuration, formatTime } from '~/utils/format'

const props = defineProps<{ timeline: Timeline; selectedId: string | null }>()
const emit = defineEmits<{ select: [stepId: string] }>()

const zoom = ref(1)
const span = computed(() => props.timeline.end - props.timeline.start)
const pct = (ts: number) => ((ts - props.timeline.start) / span.value) * 100
const ticks = computed(() => axisTicks(span.value).filter((t) => t < span.value)) // a tick at the very end would force a scrollbar

// Colours follow the status palette: green done, blue running, amber an open wait, red failed, grey waiting in a queue.
const BAR: Record<Segment['outcome'], string> = {
  completed: 'bg-success/80 border-success',
  open: 'bg-active/80 border-active animate-pulse motion-reduce:animate-none',
  failed: 'bg-danger/80 border-danger',
  timed_out: 'bg-danger/40 border-danger border-dashed',
  aborted: 'bg-muted-foreground/40 border-muted-foreground',
}
// Waiting kinds are drawn lighter with a dashed edge, so they never read as compute.
const PASSIVE: Segment['kind'][] = ['waiting', 'timer', 'backoff', 'child']
// An open wait (signal, timer, backoff, child) is amber like the waiting and retry statuses; only open compute is blue.
const OPEN_WAIT = 'bg-warning/80 border-warning animate-pulse motion-reduce:animate-none'
const barClass = (s: Segment) =>
  s.kind === 'queued'
    ? 'bg-muted-foreground/25 border-muted-foreground/50'
    : [s.outcome === 'open' && PASSIVE.includes(s.kind) ? OPEN_WAIT : BAR[s.outcome], PASSIVE.includes(s.kind) && 'border-dashed opacity-70']
const label = (s: Segment) => `${s.kind === 'running' ? 'attempt' : s.kind} ${s.attempt}`

function bounds(s: Segment) {
  const end = s.end ?? props.timeline.end
  return { left: `${pct(s.start)}%`, width: `max(4px, ${Math.max(0, pct(end) - pct(s.start))}%)` }
}
const describe = (stepId: string, s: Segment) =>
  `${stepId}, ${label(s)}, ${s.outcome === 'open' ? 'in progress' : s.outcome}, ${formatTime(s.start)}, ${formatDuration((s.end ?? props.timeline.end) - s.start)}`
</script>

<template>
  <div class="rounded-lg border" data-testid="timeline">
    <div class="flex items-center justify-between gap-2 border-b px-4 py-2 text-xs text-muted-foreground">
      <span>{{ formatTime(timeline.start) }} → {{ formatTime(timeline.end) }} · {{ formatDuration(span) }}</span>
      <div class="flex items-center gap-1">
        <span class="mr-2 hidden items-center gap-3 sm:flex" aria-hidden="true">
          <i class="inline-block size-2.5 rounded-sm bg-success/80" /> done <i class="inline-block size-2.5 rounded-sm bg-active/80" /> running <i class="inline-block size-2.5 rounded-sm bg-danger/80" /> failed <i class="inline-block size-2.5 rounded-sm bg-muted-foreground/30" /> queued
          <i class="inline-block size-2.5 rounded-sm border border-dashed border-muted-foreground bg-muted-foreground/20" /> waiting / timer / backoff
        </span>
        <Button variant="ghost" size="icon-sm" aria-label="Zoom out" :disabled="zoom <= 1" @click="zoom = Math.max(1, zoom / 2)"><Minus /></Button>
        <span class="w-8 text-center tabular-nums">{{ zoom }}×</span>
        <Button variant="ghost" size="icon-sm" aria-label="Zoom in" :disabled="zoom >= 16" @click="zoom = Math.min(16, zoom * 2)"><Plus /></Button>
      </div>
    </div>

    <div v-if="timeline.rows.length === 0" class="px-4 py-12 text-center text-sm text-muted-foreground">No step activity yet.</div>
    <div v-else class="grid grid-cols-[8rem_1fr] sm:grid-cols-[11rem_1fr]">
      <div>
        <div class="h-8 border-b" />
        <div v-for="row in timeline.rows" :key="row.stepId" class="flex h-9 items-center truncate border-b px-3 font-mono text-xs last:border-b-0" :class="[row.stepId === selectedId ? 'bg-accent' : '', row.stepId.startsWith('compensate:') && 'text-danger']" :title="row.stepId">
          {{ row.stepId }}
        </div>
      </div>
      <div class="overflow-x-auto" tabindex="0" role="group" aria-label="Execution timeline, scrolls horizontally">
        <div :style="{ width: `${zoom * 100}%`, minWidth: '100%' }" class="relative">
          <div class="relative h-8 border-b">
            <span v-for="t in ticks" :key="t" class="absolute top-0 h-full border-l pl-1 pt-2 font-mono text-[10px] text-muted-foreground" :style="{ left: `${(t / span) * 100}%` }">+{{ formatDuration(t) }}</span>
          </div>
          <!-- Bars can be a few pixels wide, so the whole row is a click target too; the bars are the keyboard-accessible controls. -->
          <div v-for="row in timeline.rows" :key="row.stepId" class="relative h-9 cursor-pointer border-b last:border-b-0" :class="row.stepId === selectedId && 'bg-accent/40'" @click="emit('select', row.stepId)">
            <span v-for="t in ticks" :key="t" class="absolute inset-y-0 border-l border-border/40" :style="{ left: `${(t / span) * 100}%` }" aria-hidden="true" />
            <button
              v-for="(s, i) in row.segments"
              :key="i"
              type="button"
              class="absolute top-1.5 h-6 rounded-sm border outline-none transition-opacity hover:opacity-80 focus-visible:ring-2 focus-visible:ring-ring"
              :class="barClass(s)"
              :style="bounds(s)"
              :aria-label="describe(row.stepId, s)"
              :title="describe(row.stepId, s)"
              :data-testid="`bar-${row.stepId}-${s.kind}-${s.attempt}`"
              @click.stop="emit('select', row.stepId)"
            />
          </div>
        </div>
      </div>
    </div>
  </div>
</template>
