<script setup lang="ts">
import { CategoryScale, Chart as ChartJS, Filler, Legend, LinearScale, LineElement, PointElement, TimeScale, Tooltip, type ChartData, type ChartOptions } from 'chart.js'
import 'chartjs-adapter-date-fns'
import { Line } from 'vue-chartjs'
import type { SeriesPoint } from '~/types/telemetry'

ChartJS.register(CategoryScale, LinearScale, TimeScale, PointElement, LineElement, Filler, Tooltip, Legend)

export interface Series {
  label: string
  points: SeriesPoint[]
  /** CSS variable name, e.g. `--active`. */
  color: string
  fill?: boolean
}

const props = defineProps<{ series: Series[]; unit?: string; height?: number }>()
const reduced = usePreferredReducedMotion()

const css = (name: string) => (import.meta.client ? getComputedStyle(document.documentElement).getPropertyValue(name).trim() || '#888' : '#888')
const colorMode = useColorMode()

const data = computed<ChartData<'line'>>(() => {
  void colorMode.value // re-read theme colours when the theme changes
  return {
    datasets: props.series.map((s) => ({
      label: s.label,
      data: s.points.map((p) => ({ x: p.t, y: p.v })),
      borderColor: css(s.color),
      backgroundColor: `color-mix(in oklch, ${css(s.color)} 18%, transparent)`,
      fill: s.fill ?? false,
      borderWidth: 1.75,
      pointRadius: 0,
      pointHoverRadius: 4,
      tension: 0.3,
    })),
  }
})

const options = computed<ChartOptions<'line'>>(() => {
  void colorMode.value
  const grid = css('--ui-border')
  const text = css('--muted-foreground')
  return {
    responsive: true,
    maintainAspectRatio: false,
    animation: reduced.value === 'reduce' ? false : { duration: 250 },
    interaction: { mode: 'index', intersect: false },
    parsing: false,
    scales: {
      x: { type: 'time', grid: { display: false }, ticks: { color: text, maxTicksLimit: 6 }, border: { color: grid } },
      y: { beginAtZero: true, grid: { color: grid }, ticks: { color: text, callback: (v) => `${v}${props.unit ?? ''}` }, border: { display: false } },
    },
    plugins: { legend: { labels: { color: text, boxWidth: 10, usePointStyle: true } }, tooltip: { callbacks: { label: (c) => `${c.dataset.label}: ${Number(c.parsed.y).toFixed(1)}${props.unit ?? ''}` } } },
  }
})
</script>

<template>
  <div :style="{ height: `${height ?? 240}px` }">
    <ClientOnly>
      <Line :data="data" :options="options" :aria-label="`Chart of ${series.map((s) => s.label).join(', ')}`" />
      <template #fallback><Skeleton class="size-full" /></template>
    </ClientOnly>
  </div>
</template>
