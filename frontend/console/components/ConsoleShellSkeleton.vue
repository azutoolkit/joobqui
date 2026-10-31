<script setup lang="ts">
import type { MetricModel } from '../types/presentation'
defineProps<{ collapsed: boolean; demo: boolean }>()
const metrics: MetricModel[] = [
  { key: 'processed', label: 'Processed jobs', value: null, tone: 'primary', series: [], description: '' },
  { key: 'completed', label: 'Completed jobs', value: null, tone: 'success', series: [], description: '' },
  { key: 'retries', label: 'Retry attempts', value: null, tone: 'warning', series: [], description: '' },
  { key: 'dead', label: 'Dead letters', value: null, tone: 'error', series: [], description: '' },
]
</script>
<template>
  <div class="console-shell console-hud min-h-dvh bg-base-200 text-base-content" :style="{ '--console-banner-height': demo ? '32px' : '0px' }" role="status" aria-label="Loading workspace"><span class="sr-only">Loading your workspace and environment access.</span><div v-if="demo" class="h-8 border-b border-base-300 bg-base-100" aria-hidden="true" /><div class="console-layout grid" :class="collapsed ? 'lg:grid-cols-[4.5rem_minmax(0,1fr)]' : 'lg:grid-cols-[14.75rem_minmax(0,1fr)]'" aria-hidden="true"><aside class="hidden min-h-dvh border-r border-base-300 bg-base-100 p-5 lg:block"><div class="skeleton h-8" :class="collapsed ? 'w-7' : 'w-32'" /><div v-for="n in 5" :key="n" class="skeleton mt-7 h-8 w-full" /></aside><div class="console-main-column min-w-0"><div class="flex h-16 items-center justify-between border-b border-base-300 bg-base-100 px-7"><div class="skeleton h-8 w-64" /><div class="skeleton size-8 rounded-full" /></div><div class="console-main p-4 md:p-7"><FleetDashboard :fleet="null" :loading="true" error="" :now="0" :demo="false" :points="[]" :metrics="metrics" :totals="{ processed: 0, completed: 0, retries: 0, delayed: 0, dead: 0, reporting: 0 }" :offset="0" :next="null" :can-connect="false" /></div></div></div></div>
</template>
