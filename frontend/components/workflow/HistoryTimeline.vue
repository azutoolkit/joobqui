<script setup lang="ts">
import type { HistoryEvent } from '~/types/workflow'
import { formatTime } from '~/utils/format'
import { eventLabel, eventNote } from '~/utils/workflowOps'

const props = defineProps<{ events: HistoryEvent[]; activeSeq: number | null; stepFilter: string | null }>()
const emit = defineEmits<{ select: [seq: number] }>()

const expanded = ref(new Set<number>())
const visible = computed(() => (props.stepFilter ? props.events.filter((e) => e.step_id === props.stepFilter) : props.events))
const toggle = (seq: number) => (expanded.value.has(seq) ? expanded.value.delete(seq) : expanded.value.add(seq), (expanded.value = new Set(expanded.value)))

const TONE: Record<string, string> = { failed: 'bg-danger', timed_out: 'bg-danger', terminated: 'bg-danger', completed: 'bg-success', fired: 'bg-success', started: 'bg-active', scheduled: 'bg-active', retrying: 'bg-warning', cancel_requested: 'bg-warning', compensation_started: 'bg-compensated', pinned: 'bg-active', step_cancelled: 'bg-warning', scope_cancelled: 'bg-warning' }
const dot = (type: string) => TONE[Object.keys(TONE).find((k) => type.endsWith(k)) ?? ''] ?? 'bg-muted-foreground'
const hasPayload = (e: HistoryEvent) => !!e.data && Object.keys(e.data).filter((k) => k !== 'optimistic').length > 0
</script>

<template>
  <ol class="relative space-y-1 border-l pl-4" aria-label="Event history">
    <li v-for="e in visible" :key="`${e.seq}-${e.data?.optimistic ? 'p' : 'r'}`" class="relative">
      <span class="absolute -left-[1.3rem] top-3 size-2.5 rounded-full ring-4 ring-background" :class="dot(e.type)" aria-hidden="true" />
      <div class="rounded-md px-2 py-1.5 text-sm" :class="activeSeq === e.seq ? 'bg-accent' : 'hover:bg-muted/50'">
        <div class="flex flex-wrap items-center gap-x-2">
          <button type="button" class="text-left font-medium outline-none hover:underline focus-visible:ring-2 focus-visible:ring-ring" :title="`Show the workflow as of event ${e.seq}`" @click="emit('select', e.seq)">
            <span class="mr-1.5 font-mono text-xs text-muted-foreground tabular-nums">#{{ e.seq }}</span>{{ eventLabel(e.type) }}
          </button>
          <Badge v-if="e.step_id" variant="muted" class="font-mono">{{ e.step_id }}<template v-if="e.attempt"> · {{ e.attempt }}</template></Badge>
          <Badge v-if="e.data?.optimistic" variant="warning">pending</Badge>
          <Badge v-if="isTrimmed(e)" variant="muted" title="This payload was shortened on the live stream; the full one is being loaded">trimmed</Badge>
          <span class="ml-auto flex items-center gap-2">
            <time class="font-mono text-xs text-muted-foreground" :datetime="new Date(e.ts).toISOString()">{{ formatTime(e.ts) }}</time>
            <button v-if="hasPayload(e)" type="button" class="text-xs text-muted-foreground underline-offset-2 hover:underline" :aria-expanded="expanded.has(e.seq)" :aria-label="`${expanded.has(e.seq) ? 'Hide' : 'Show'} payload of event ${e.seq}`" @click="toggle(e.seq)">
              {{ expanded.has(e.seq) ? 'hide' : 'payload' }}
            </button>
          </span>
        </div>
        <p v-if="eventNote(e)" class="text-xs text-muted-foreground">{{ eventNote(e) }}</p>
        <JsonViewer v-if="expanded.has(e.seq)" class="mt-2" :value="e.data" max-height="16rem" />
      </div>
    </li>
    <li v-if="visible.length === 0" class="py-6 text-sm text-muted-foreground">No events{{ stepFilter ? ` for ${stepFilter}` : '' }}.</li>
  </ol>
</template>
