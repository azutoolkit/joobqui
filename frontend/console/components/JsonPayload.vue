<script setup lang="ts">
import { Braces, Check, Copy } from 'lucide-vue-next'
import { formatJsonPayload } from '../utils/jsonPayload'
const props = withDefaults(defineProps<{ value: unknown; copyStatus?: 'idle' | 'copying' | 'copied' | 'error'; copyError?: string; copyDisabled?: boolean; filename?: string }>(), { copyStatus: 'idle', copyError: '', copyDisabled: false, filename: 'payload.json' })
const emit = defineEmits<{ copy: [value: unknown] }>()
const formatted = computed(() => formatJsonPayload(props.value))
</script>
<template>
  <div class="azu-code-block overflow-hidden rounded-xl border border-base-300">
    <div class="flex h-10 items-center gap-2 border-b border-base-300 px-3 text-[10px] console-muted"><Braces class="size-3.5" /><span class="font-mono">{{ filename }}</span><span class="ml-auto hidden font-mono sm:inline">JSON · {{ formatted.lines }} lines</span><button class="btn btn-ghost btn-xs gap-1.5 font-sans text-[10px]" :aria-label="copyStatus === 'copied' ? 'JSON copied' : 'Copy JSON'" :disabled="!formatted.copyable || copyDisabled || copyStatus === 'copying'" @click="emit('copy', value)"><Check v-if="copyStatus === 'copied'" class="size-3 text-success" /><Copy v-else class="size-3" />{{ copyStatus === 'copied' ? 'Copied' : copyStatus === 'copying' ? 'Copying…' : 'Copy' }}</button></div>
    <p v-if="!formatted.copyable" class="p-4 text-xs text-warning" role="status">{{ formatted.message }}</p>
    <pre v-else class="max-h-80 overflow-auto p-4 font-mono text-[11px] leading-6" tabindex="0" aria-label="JSON details"><code><span v-for="(token, i) in formatted.tokens" :key="i" :class="`azu-code-${token.kind}`">{{ token.text }}</span></code></pre>
    <p v-if="copyError" class="border-t border-error/20 bg-error/5 px-3 py-2 text-[10px] text-error" role="alert">{{ copyError }}</p>
    <span class="sr-only" aria-live="polite">{{ copyStatus === 'copied' ? 'JSON copied to clipboard.' : '' }}</span>
  </div>
</template>
