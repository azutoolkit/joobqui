<script setup lang="ts">
import { ArrowDownRight, ArrowUpRight } from 'lucide-vue-next'
import { TransitionPresets, useTransition } from '@vueuse/core'
import type { Component } from 'vue'

const props = withDefaults(defineProps<{
  label: string
  value: number | null
  /** Value from the first load, for the change indicator. */
  baseline?: number | null
  format?: (n: number) => string
  icon?: Component
  series?: number[]
  /** Whether a rising value is bad (failures) or good (throughput). */
  risingIsBad?: boolean
  loading?: boolean
}>(), { format: (n: number) => Math.round(n).toLocaleString() })

const reduced = usePreferredReducedMotion()
const animated = useTransition(computed(() => props.value ?? 0), { duration: computed(() => (reduced.value === 'reduce' ? 0 : 500)), transition: TransitionPresets.easeOutCubic })
const delta = computed(() => (props.value != null && props.baseline != null ? props.value - props.baseline : 0))
const bad = computed(() => (props.risingIsBad ? delta.value > 0 : delta.value < 0))
</script>

<template>
  <Card class="gap-3 py-4">
    <CardHeader class="flex-row items-center justify-between gap-2 space-y-0">
      <CardTitle class="flex items-center gap-2 font-medium text-muted-foreground">
        <component :is="icon" v-if="icon" class="size-4" aria-hidden="true" />{{ label }}
      </CardTitle>
      <Sparkline v-if="series && series.length > 1" :values="series" />
    </CardHeader>
    <CardContent class="flex items-end justify-between gap-2">
      <Skeleton v-if="loading" class="h-8 w-24" />
      <p v-else class="font-mono text-2xl font-semibold tabular-nums" data-testid="kpi-value">{{ value == null ? '—' : format(animated) }}</p>
      <p v-if="!loading && delta !== 0" class="flex items-center gap-0.5 text-xs font-medium" :class="bad ? 'text-danger' : 'text-success'">
        <component :is="delta > 0 ? ArrowUpRight : ArrowDownRight" class="size-3.5" aria-hidden="true" />
        <span class="sr-only">{{ delta > 0 ? 'up' : 'down' }}</span>{{ format(Math.abs(delta)) }}
      </p>
    </CardContent>
  </Card>
</template>
