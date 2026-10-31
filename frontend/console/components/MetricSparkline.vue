<script setup lang="ts">
import type { Tone } from '../types/presentation'
const props = defineProps<{ values: number[]; tone: Tone; label: string; large?: boolean }>()
const points = computed(() => { const low = Math.min(...props.values), high = Math.max(...props.values); return props.values.map((v, i) => `${i / Math.max(1, props.values.length - 1) * 120},${30 - (v - low) / Math.max(1, high - low) * 24}`).join(' ') })
const colors: Record<Tone, string> = { primary: 'var(--color-primary)', success: 'var(--color-success)', warning: 'var(--color-warning)', error: 'var(--color-error)', neutral: 'var(--color-base-content)' }
</script>
<template><svg v-if="values.length > 1" viewBox="0 0 120 36" :class="large ? 'h-full w-full' : 'h-9 w-full'" preserveAspectRatio="none" role="img" :aria-label="label"><polygon :points="`0,36 ${points} 120,36`" :fill="colors[tone]" fill-opacity="0.07" /><polyline :points="points" fill="none" :stroke="colors[tone]" stroke-width="1.6" vector-effect="non-scaling-stroke" stroke-linecap="round" stroke-linejoin="round" /></svg><span v-else class="console-muted text-[9px]">Awaiting samples</span></template>
