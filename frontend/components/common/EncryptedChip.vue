<script setup lang="ts">
import { Lock } from 'lucide-vue-next'

/**
 * Stands for a value sealed by `encrypted_property` (the API sends `[encrypted]`; it holds no key). The word is drawn from
 * an attribute, not written as text, so selecting or copying the page never carries it along as if it were data.
 */
withDefaults(defineProps<{ label?: string }>(), { label: 'encrypted' })
</script>

<template>
  <span
    role="img"
    :aria-label="`${label} value, not shown`"
    :title="`This value is ${label}; the console cannot show it`"
    :data-label="label"
    data-testid="encrypted-chip"
    class="inline-flex select-none items-center gap-1 rounded border border-dashed border-border bg-muted px-1.5 py-0.5 align-middle font-sans text-[11px] font-medium italic text-muted-foreground before:content-[attr(data-label)]"
  ><Lock class="size-3" aria-hidden="true" /></span>
</template>
