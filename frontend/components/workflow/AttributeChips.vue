<script setup lang="ts">
import type { AttributeValues } from '~/types/workflow'

/** The attributes of a run on one line each pair, for a table row; the first few, then a count. */
const props = withDefaults(defineProps<{ attributes?: AttributeValues; max?: number }>(), { max: 3 })
const attrStore = useWorkflowAttributeStore()
const entries = computed(() => Object.entries(props.attributes ?? {}))
</script>

<template>
  <ul v-if="entries.length" class="flex flex-wrap items-center gap-1" :aria-label="`${entries.length} search attributes`" data-testid="attribute-chips">
    <li v-for="[name, value] in entries.slice(0, max)" :key="name" class="inline-flex max-w-48 items-center gap-1 rounded border bg-muted/40 px-1.5 py-0.5 text-xs">
      <span class="shrink-0 text-muted-foreground">{{ name }}</span>
      <span class="truncate"><AttributeValue :value="value" :def="attrStore.byName(name)" /></span>
    </li>
    <li v-if="entries.length > max" class="text-xs text-muted-foreground">+{{ entries.length - max }}</li>
  </ul>
  <span v-else class="text-xs text-muted-foreground">—</span>
</template>
