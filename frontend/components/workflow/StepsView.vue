<script setup lang="ts">
import type { HistoryEvent, StepView, WorkflowDetail } from '~/types/workflow'
import { EVENT_TONE_CLASS, eventDetail, eventTone, eventTypeName, stepDetail, stepDot } from '~/utils/stepsView'

/**
 * A run as a vertical list of steps next to its event history, with a scrubber. `workflow` is the store's view,
 * already folded up to `scrubSeq` by deriveStateAt, so moving the scrubber shows the steps as of that event.
 */
const props = defineProps<{ workflow: WorkflowDetail; events: HistoryEvent[]; scrubSeq: number | null; maxSeq: number; selectedId: string | null }>()
const emit = defineEmits<{ select: [stepId: string]; 'update:scrubSeq': [seq: number | null] }>()

const position = computed(() => props.scrubSeq ?? props.maxSeq)
const steps = computed<StepView[]>(() => [...props.workflow.steps, ...props.workflow.compensations.filter((c) => c.status !== 'pending')])
// The history up to the scrubbed event; the rest is shown faded so the future stays readable.
const isFuture = (e: HistoryEvent) => e.seq > position.value

const DOT: Record<ReturnType<typeof stepDot>, string> = {
  done: 'border-success bg-success',
  current: 'border-active bg-background',
  failed: 'border-danger bg-danger',
  pending: 'border-muted-foreground/50 bg-background',
}
const CARD: Record<ReturnType<typeof stepDot>, string> = {
  done: 'border-success/30 bg-success/5',
  current: 'border-active/50 bg-active/5',
  failed: 'border-danger/40 bg-danger/5',
  pending: 'border-border',
}
const display = (s: StepView) => (s.compensated ? 'compensated' : s.status)

function scrub(v: number[] | undefined) {
  const seq = v?.[0] ?? props.maxSeq
  emit('update:scrubSeq', seq >= props.maxSeq ? null : seq)
}
</script>

<template>
  <div class="grid gap-6 rounded-lg border bg-card/40 p-4 lg:grid-cols-[minmax(0,1fr)_minmax(0,1.1fr)]" data-testid="steps-view">
    <section aria-label="Steps" class="min-w-0">
      <p class="mb-3 flex flex-wrap items-center gap-2 font-mono text-xs text-muted-foreground">
        <span>{{ workflow.name }}</span><span aria-hidden="true">·</span><span class="text-foreground">{{ workflow.id.slice(0, 8) }}</span>
        <StatusBadge :status="workflow.status" />
      </p>
      <ol class="relative space-y-2.5">
        <li v-for="(step, i) in steps" :key="step.id" class="relative grid grid-cols-[1.25rem_minmax(0,1fr)] gap-3" :data-testid="`steps-row-${step.id}`" :data-dot="stepDot(step)">
          <span v-if="i < steps.length - 1" class="absolute left-[0.59rem] top-5 -bottom-3 w-px bg-border" aria-hidden="true" />
          <span class="relative z-[1] mt-3 size-3.5 rounded-full border-2" :class="DOT[stepDot(step)]" aria-hidden="true" />
          <button
            type="button"
            class="min-w-0 rounded-lg border px-3 py-2 text-left transition-colors hover:border-foreground/40"
            :class="[CARD[stepDot(step)], selectedId === step.id && 'ring-2 ring-foreground/60']"
            @click="emit('select', step.id)"
          >
            <span class="flex items-center justify-between gap-2">
              <span class="truncate font-mono text-sm">{{ step.id }}</span>
              <StatusBadge :status="display(step)" />
            </span>
            <span class="mt-0.5 block truncate font-mono text-[11px] text-muted-foreground">{{ stepDetail(step) }}</span>
          </button>
        </li>
      </ol>
    </section>

    <section aria-label="Event history" class="min-w-0">
      <div class="mb-3 flex items-center justify-between font-mono text-xs uppercase tracking-wider text-muted-foreground">
        <span>Event history</span>
        <span class="normal-case tabular-nums" data-testid="steps-seq">seq {{ position }} / {{ maxSeq }}</span>
      </div>
      <Slider class="mb-4" :model-value="[position]" :min="0" :max="Math.max(maxSeq, 1)" :step="1" label="Event position" :disabled="maxSeq < 1" @update:model-value="scrub" />
      <ol class="max-h-[32rem] space-y-1.5 overflow-auto pr-1" aria-label="Events">
        <li v-for="e in events" :key="`${e.seq}-${e.data?.optimistic ? 'p' : 'r'}`">
          <button
            type="button"
            class="grid w-full grid-cols-[2.5rem_minmax(0,1fr)] gap-2 rounded-lg border px-3 py-2 text-left font-mono text-xs transition-colors hover:border-foreground/40"
            :class="[isFuture(e) && 'opacity-45', e.seq === position && scrubSeq !== null && 'border-foreground/50 bg-accent']"
            :title="`Show the run as of event ${e.seq}`"
            :data-testid="`steps-event-${e.seq}`"
            @click="emit('update:scrubSeq', e.seq >= maxSeq ? null : e.seq)"
          >
            <span class="tabular-nums text-muted-foreground">#{{ e.seq }}</span>
            <span class="min-w-0">
              <span class="block truncate"><span :class="EVENT_TONE_CLASS[eventTone(e.type)]">{{ eventTypeName(e.type) }}</span><span v-if="e.step_id" class="text-foreground"> · {{ e.step_id }}</span></span>
              <span v-if="eventDetail(e)" class="mt-0.5 block truncate text-muted-foreground">{{ eventDetail(e) }}</span>
            </span>
          </button>
        </li>
      </ol>
    </section>
  </div>
</template>
