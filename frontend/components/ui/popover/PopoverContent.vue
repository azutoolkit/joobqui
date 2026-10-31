<script setup lang="ts">
import type { HTMLAttributes } from 'vue'
import { PopoverContent, PopoverPortal, useForwardPropsEmits, type PopoverContentEmits, type PopoverContentProps } from 'reka-ui'
import { reactiveOmit } from '@vueuse/core'
import { cn } from '~/utils/cn'

const props = withDefaults(defineProps<PopoverContentProps & { class?: HTMLAttributes['class'] }>(), { sideOffset: 6, align: 'center' })
const emits = defineEmits<PopoverContentEmits>()
const forwarded = useForwardPropsEmits(reactiveOmit(props, 'class'), emits)
</script>

<template>
  <PopoverPortal>
    <PopoverContent v-bind="{ ...forwarded, ...$attrs }" :class="cn('app-glass z-50 w-72 rounded-lg p-4 shadow-md outline-none animate-in fade-in-0 zoom-in-95', props.class)">
      <slot />
    </PopoverContent>
  </PopoverPortal>
</template>
