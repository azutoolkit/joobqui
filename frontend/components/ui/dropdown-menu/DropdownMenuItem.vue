<script setup lang="ts">
import type { HTMLAttributes } from 'vue'
import { DropdownMenuItem, useForwardPropsEmits, type DropdownMenuItemEmits, type DropdownMenuItemProps } from 'reka-ui'
import { reactiveOmit } from '@vueuse/core'
import { cn } from '~/utils/cn'

const props = defineProps<DropdownMenuItemProps & { class?: HTMLAttributes['class']; destructive?: boolean }>()
const emits = defineEmits<DropdownMenuItemEmits>()
const forwarded = useForwardPropsEmits(reactiveOmit(props, 'class', 'destructive'), emits)
</script>

<template>
  <DropdownMenuItem v-bind="forwarded" :class="cn('relative flex cursor-default select-none items-center gap-2 rounded-md px-2 py-1.5 text-sm outline-none data-[highlighted]:bg-accent data-[highlighted]:text-accent-foreground data-[disabled]:pointer-events-none data-[disabled]:opacity-50 [&_svg]:size-4 [&_svg]:shrink-0', destructive && 'text-danger data-[highlighted]:bg-danger/10 data-[highlighted]:text-danger', props.class)">
    <slot />
  </DropdownMenuItem>
</template>
