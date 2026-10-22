<script setup lang="ts">
import { Handle, Position } from '@vue-flow/core'
import { Activity, Clock, GitBranch, Radio, Undo2 } from 'lucide-vue-next'
import type { Component } from 'vue'
import type { StepDisplayStatus, StepView } from '~/types/workflow'
import { NODE_HEIGHT, NODE_WIDTH } from '~/utils/dag-layout'
import { titleCase } from '~/utils/format'

const props = defineProps<{ data: { step: StepView; selected: boolean } }>()

const ICONS: Record<string, Component> = { activity: Activity, signal: Radio, timer: Clock, child_workflow: GitBranch, compensation: Undo2 }
const TONE: Record<StepDisplayStatus, string> = {
  pending: 'border-border text-muted-foreground',
  scheduled: 'border-active/50',
  running: 'border-active shadow-[0_0_0_3px_color-mix(in_oklch,var(--active)_25%,transparent)]',
  waiting: 'border-warning/70',
  retry_wait: 'border-warning',
  completed: 'border-success/60',
  failed: 'border-danger',
  skipped: 'border-border border-dashed text-muted-foreground',
  compensated: 'border-compensated',
  timed_out: 'border-danger border-dashed',
}
const display = computed<StepDisplayStatus>(() => {
  const s = props.data.step
  if (s.compensated) return 'compensated'
  return s.error?.type === 'timeout' && s.status === 'failed' ? 'timed_out' : s.status
})
</script>

<template>
  <div
    class="glass rounded-lg border-2 px-3 py-2 text-left text-sm transition-shadow"
    :class="[TONE[display], data.selected && 'ring-2 ring-ring']"
    :style="{ width: `${NODE_WIDTH}px`, minHeight: `${NODE_HEIGHT}px` }"
    :data-testid="`step-${data.step.id}`"
    :data-status="display"
  >
    <Handle type="target" :position="Position.Left" class="!size-2 !border-0 !bg-muted-foreground" />
    <div class="flex items-center gap-2">
      <component :is="ICONS[data.step.kind]" class="size-4 shrink-0 text-muted-foreground" aria-hidden="true" />
      <span class="truncate font-medium">{{ data.step.id }}</span>
    </div>
    <div class="mt-1.5 flex items-center justify-between gap-2">
      <StatusBadge :status="display" />
      <span v-if="data.step.attempt > 1" class="text-xs text-muted-foreground tabular-nums">attempt {{ data.step.attempt }}</span>
    </div>
    <p v-if="data.step.activity" class="mt-1 truncate font-mono text-[11px] text-muted-foreground">{{ data.step.activity }}</p>
    <p v-else class="mt-1 text-[11px] text-muted-foreground">{{ titleCase(data.step.kind) }}</p>
    <Handle type="source" :position="Position.Right" class="!size-2 !border-0 !bg-muted-foreground" />
  </div>
</template>
