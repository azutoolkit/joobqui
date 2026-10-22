<script setup lang="ts">
import { History, Radio } from 'lucide-vue-next'

const props = defineProps<{ modelValue: number | null; max: number }>()
const emit = defineEmits<{ 'update:modelValue': [value: number | null] }>()
const value = computed(() => [props.modelValue ?? props.max])
const live = computed(() => props.modelValue === null || props.modelValue >= props.max)
</script>

<template>
  <div class="flex items-center gap-3 rounded-xl border px-4 py-3">
    <History class="size-4 shrink-0 text-muted-foreground" aria-hidden="true" />
    <div class="flex-1">
      <Slider :model-value="value" :min="0" :max="Math.max(props.max, 1)" :step="1" label="Event position" :disabled="max < 1" @update:model-value="(v) => emit('update:modelValue', v && v[0]! >= max ? null : (v?.[0] ?? null))" />
    </div>
    <span class="w-28 text-right font-mono text-xs tabular-nums text-muted-foreground" aria-live="polite">{{ live ? 'live' : `event ${modelValue} / ${max}` }}</span>
    <Button size="sm" :variant="live ? 'secondary' : 'default'" :disabled="live" @click="emit('update:modelValue', null)"><Radio /> Live</Button>
  </div>
</template>
