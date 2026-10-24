<script setup lang="ts">
import type { AttributeValue } from '~/types/workflow'
import type { AttributeDef } from '~/types/workflowFeatures'
import { showAttribute } from '~/utils/attributes'

/** One attribute value. Sealed (`[encrypted]`) and hidden (`[redacted]`, or a masked name) values are chips that carry no text. */
const props = defineProps<{ value: AttributeValue; def?: AttributeDef }>()
const shown = computed(() => showAttribute(props.def, props.value))
</script>

<template>
  <EncryptedChip v-if="shown.kind === 'encrypted'" />
  <EncryptedChip v-else-if="shown.kind === 'hidden'" label="hidden" />
  <span v-else class="break-all font-mono text-xs">{{ shown.text }}</span>
</template>
