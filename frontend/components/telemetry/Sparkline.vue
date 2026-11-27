<script setup lang="ts">
const props = withDefaults(defineProps<{ values: number[]; width?: number; height?: number }>(), { width: 96, height: 28 })

const path = computed(() => {
  const v = props.values
  if (v.length < 2) return ''
  const min = Math.min(...v)
  const span = Math.max(...v) - min || 1
  return v.map((x, i) => `${i ? 'L' : 'M'}${((i / (v.length - 1)) * props.width).toFixed(1)},${(props.height - 2 - ((x - min) / span) * (props.height - 4)).toFixed(1)}`).join(' ')
})
</script>

<template>
  <svg :width="width" :height="height" :viewBox="`0 0 ${width} ${height}`" class="text-muted-foreground" aria-hidden="true" focusable="false">
    <path v-if="path" :d="path" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linejoin="round" stroke-linecap="round" />
  </svg>
</template>
