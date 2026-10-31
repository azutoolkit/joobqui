<script setup lang="ts">
import { AlertTriangle, CheckCheck, RotateCcw, Zap } from 'lucide-vue-next'
import type { MetricModel } from '../types/presentation'
defineProps<{ metric: MetricModel; loading: boolean; stale: boolean }>()
const icons = { processed: Zap, completed: CheckCheck, retries: RotateCcw, dead: AlertTriangle }
const classes = { primary: 'text-primary bg-primary/8 border-primary/15', success: 'text-success bg-success/8 border-success/15', warning: 'text-warning bg-warning/8 border-warning/15', error: 'text-error bg-error/8 border-error/15', neutral: 'text-base-content bg-base-200 border-base-300' }
const dots = { primary: 'bg-primary', success: 'bg-success', warning: 'bg-warning', error: 'bg-error', neutral: 'bg-base-content/30' }
const count = (value: number) => new Intl.NumberFormat('en', { notation: 'compact', maximumFractionDigits: 1 }).format(value)
</script>
<template>
  <article :data-metric-key="metric.key" class="fleet-metric console-panel group relative flex h-40 flex-col overflow-hidden p-4 transition-shadow duration-200 hover:shadow-md hover:shadow-black/5 sm:p-5" :aria-busy="loading">
    <div class="pointer-events-none absolute inset-x-0 top-0 h-px bg-gradient-to-r from-transparent via-base-content/8 to-transparent" aria-hidden="true" />
    <div class="flex items-center justify-between gap-2"><h2 class="console-muted text-[11px] font-medium">{{ metric.label }}</h2><span class="grid size-7 shrink-0 place-items-center rounded-md border" :class="classes[metric.tone]" aria-hidden="true"><component :is="icons[metric.key]" class="size-3.5" /></span></div>
    <div class="metric-value-row mt-3 flex h-10 items-center justify-between gap-2">
      <div v-if="loading" class="skeleton h-8 w-14 sm:w-24" aria-hidden="true" />
      <Transition v-else name="hud-number" appear><span :key="metric.key" class="metric-value font-mono text-[24px] leading-none font-semibold tracking-[-.055em] tabular-nums sm:text-[34px]" :title="metric.value?.toLocaleString()">{{ metric.value === null ? '—' : count(metric.value) }}</span></Transition>
      <div class="metric-sparkline flex h-9 w-9 shrink-0 items-center justify-end sm:w-20"><div v-if="loading" class="skeleton h-8 w-full" aria-hidden="true" /><MetricSparkline v-else :values="metric.series" :tone="metric.tone" :label="`${metric.label} trend for the selected scope`" /></div>
    </div>
    <div class="metric-description mt-auto flex min-h-4 items-center gap-1.5 text-[10px]">
      <div v-if="loading" class="skeleton h-3 w-40 max-w-full" aria-hidden="true" />
      <template v-else><span v-if="stale" class="rounded-full bg-warning/10 px-1.5 py-0.5 font-medium text-warning">Stale</span><span v-else class="size-1 shrink-0 rounded-full" :class="metric.value === null ? 'bg-base-content/30' : dots[metric.tone]" aria-hidden="true" /><span class="console-muted truncate">{{ metric.description }}</span></template>
    </div>
  </article>
</template>
