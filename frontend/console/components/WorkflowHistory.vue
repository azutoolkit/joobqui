<script setup lang="ts">
defineProps<{ history: unknown[]; offset: number; total: number; loading: boolean; error: string; copyKey: string; copyStatus: 'idle' | 'copying' | 'copied' | 'error'; copyError: string }>()
const emit = defineEmits<{ page: [offset: number]; copy: [value: unknown] }>()
</script>
<template>
      <section class="console-panel space-y-3 p-4" aria-label="Execution history">
        <div class="flex items-center justify-between gap-3"><h2 class="text-xs font-semibold">Execution history · redacted</h2><span class="console-muted font-mono text-[10px]">{{ offset }}–{{ offset + history.length }} of {{ total }}</span></div>
        <p v-if="error" class="text-xs text-error" role="alert">{{ error }} Previous history retained.</p>
        <div v-if="loading" class="skeleton h-48" aria-label="Loading execution history" />
        <JsonPayload v-else :value="history" filename="history.json" :copy-status="copyKey === 'history' ? copyStatus : 'idle'" :copy-error="copyKey === 'history' ? copyError : ''" @copy="emit('copy', $event)" />
        <div class="flex gap-2"><button class="btn btn-ghost btn-xs" :disabled="offset === 0 || loading" @click="emit('page', Math.max(0, offset - 25))">Previous events</button><button class="btn btn-ghost btn-xs" :disabled="offset + 25 >= total || loading" @click="emit('page', offset + 25)">Next events</button></div>
      </section>
</template>
