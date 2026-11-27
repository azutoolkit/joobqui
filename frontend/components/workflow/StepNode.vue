<script setup lang="ts">
import { Handle, Position } from '@vue-flow/core'
import { Activity, Clock, GitBranch, Radio, Undo2 } from 'lucide-vue-next'
import type { Component } from 'vue'
import type { StepDisplayStatus, StepView } from '~/types/workflow'
import { DEFAULT_GRAPH_DIRECTION, NODE_HEIGHT, NODE_WIDTH, type GraphDirection } from '~/utils/dag-layout'
import { titleCase } from '~/utils/format'

const props = defineProps<{ data: { step: StepView; selected: boolean; direction?: GraphDirection } }>()
// Edges enter on the left and leave on the right by default; top and bottom in a top-to-bottom graph.
const vertical = computed(() => (props.data.direction ?? DEFAULT_GRAPH_DIRECTION) === 'TB')

const ICONS: Record<string, Component> = { activity: Activity, signal: Radio, timer: Clock, child_workflow: GitBranch, compensation: Undo2 }
// Green = done, blue = running (as in the timeline and the Steps view), amber = waiting on something, red = failed or
// undone, grey = not started.
const TONE: Record<StepDisplayStatus, string> = {
  pending: 'border-border text-muted-foreground',
  scheduled: 'border-active/50',
  running: 'border-active',
  waiting: 'border-warning border-dashed',
  retry_wait: 'border-warning',
  completed: 'border-success/60',
  failed: 'border-danger',
  skipped: 'border-border border-dashed text-muted-foreground',
  cancelled: 'border-muted-foreground border-dotted text-muted-foreground',
  compensated: 'border-danger border-dashed',
  timed_out: 'border-danger border-dashed',
}
// The badge takes StatusBadge's own colour, except a compensated step: undone reads as red here, like its border.
const TONE_BADGE: Partial<Record<StepDisplayStatus, 'danger'>> = { compensated: 'danger' }
const display = computed<StepDisplayStatus>(() => {
  const s = props.data.step
  if (s.compensated) return 'compensated'
  return s.error?.type === 'timeout' && s.status === 'failed' ? 'timed_out' : s.status
})
</script>

<template>
  <div
    class="app-glass rounded-lg border-2 px-3 py-2 text-left text-sm transition-colors"
    :class="[TONE[display], data.selected && 'ring-2 ring-foreground/60']"
    :style="{ width: `${NODE_WIDTH}px`, minHeight: `${NODE_HEIGHT}px` }"
    :data-testid="`step-${data.step.id}`"
    :data-status="display"
  >
    <Handle type="target" :position="vertical ? Position.Top : Position.Left" class="!size-2 !border-0 !bg-muted-foreground" />
    <div class="flex items-center gap-2">
      <component :is="ICONS[data.step.kind]" class="size-4 shrink-0 text-muted-foreground" aria-hidden="true" />
      <span class="truncate font-medium">{{ data.step.id }}</span>
    </div>
    <div class="mt-1.5 flex items-center justify-between gap-2">
      <StatusBadge :status="display" :tone="TONE_BADGE[display]" />
      <span v-if="data.step.attempt > 1" class="text-xs text-muted-foreground tabular-nums">attempt {{ data.step.attempt }}</span>
    </div>
    <p v-if="data.step.activity" class="mt-1 truncate font-mono text-[11px] text-muted-foreground">{{ data.step.activity }}</p>
    <p v-else class="mt-1 text-[11px] text-muted-foreground">{{ titleCase(data.step.kind) }}</p>
    <p v-if="data.step.scope" class="truncate text-[11px] text-muted-foreground" :title="`Cancellation scope ${data.step.scope}`" data-testid="step-scope">scope {{ data.step.scope }}</p>
    <Handle type="source" :position="vertical ? Position.Bottom : Position.Right" class="!size-2 !border-0 !bg-muted-foreground" />
  </div>
</template>
