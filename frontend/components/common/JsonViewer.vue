<script setup lang="ts">
import { Check, Copy } from 'lucide-vue-next'
import { tokenizeJson } from '~/utils/json-tokens'

const props = defineProps<{ value: unknown; maxHeight?: string }>()
const text = computed(() => JSON.stringify(props.value ?? null, null, 2))
const tokens = computed(() => tokenizeJson(text.value))
const copied = ref(false)

async function copy() {
  try {
    await navigator.clipboard.writeText(text.value)
    copied.value = true
    setTimeout(() => (copied.value = false), 1500)
  } catch {
    // clipboard unavailable (insecure context); selecting the text still works
  }
}

// The code colours of the theme (assets/css/main.css): status colours stay for statuses.
const COLORS: Record<string, string> = { key: 'azu-code-key', string: 'azu-code-string', number: 'azu-code-number', literal: 'azu-code-literal', punct: 'azu-code-punctuation' }
</script>

<template>
  <div class="relative rounded-lg border bg-muted/40">
    <Button variant="ghost" size="icon-sm" class="absolute right-1.5 top-1.5" aria-label="Copy JSON" @click="copy">
      <Check v-if="copied" /><Copy v-else />
    </Button>
    <pre class="overflow-auto p-3 pr-10 font-mono text-xs leading-relaxed" :style="{ maxHeight: maxHeight ?? '24rem' }" tabindex="0"><code><template v-for="(t, i) in tokens" :key="i"><EncryptedChip v-if="t.type === 'encrypted'" :label="t.text === '&quot;[redacted]&quot;' ? 'hidden' : 'encrypted'" /><span v-else :class="COLORS[t.type]">{{ t.text }}</span></template></code></pre>
  </div>
</template>
