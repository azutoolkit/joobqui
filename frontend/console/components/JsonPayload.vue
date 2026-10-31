<script setup lang="ts">
const props = defineProps<{ value: unknown }>()
// Token rendering uses text nodes; payloads never become HTML.
const tokens = computed(() => (JSON.stringify(props.value, null, 2) ?? 'null').split(/("(?:\\.|[^"\\])*"\s*:|"(?:\\.|[^"\\])*"|\btrue\b|\bfalse\b|\bnull\b|-?\d+(?:\.\d+)?)/g).filter(Boolean).map(text => ({ text, color: /^".*:\s*$/.test(text) ? 'text-primary' : text.startsWith('"') ? 'text-success' : /^(true|false|null)$/.test(text) ? 'text-secondary' : /^-?\d/.test(text) ? 'text-warning' : 'console-muted' })))
</script>
<template><pre class="max-h-80 overflow-auto rounded-lg border border-base-300 bg-base-200 p-4 font-mono text-[11px] leading-relaxed" tabindex="0" aria-label="JSON details"><code><span v-for="(token, i) in tokens" :key="i" :class="token.color">{{ token.text }}</span></code></pre></template>
