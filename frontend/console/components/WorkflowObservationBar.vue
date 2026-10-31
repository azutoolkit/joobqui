<script setup lang="ts">
import type { OperationRow } from '../types/operations'
defineProps<{ runs: OperationRow[]; selected: string | null; loading: boolean; stale: boolean; observedAt: string; error: string; offset: number; next: number | null }>()
const emit = defineEmits<{ choose: [id: string]; refresh: []; page: [offset: number] }>()
</script>
<template>
      <section class="console-panel space-y-3 p-4" aria-label="Live workflow observations">
        <div class="flex flex-wrap items-end gap-3"><label class="fieldset min-w-64"><span class="fieldset-legend">Workflow execution</span><select class="select select-sm" :value="selected ?? ''" :disabled="loading" @change="emit('choose', ($event.target as HTMLSelectElement).value)"><option v-if="!runs.length" value="">No executions on this page</option><option v-for="run in runs" :key="run.id" :value="run.id">{{ run.name ?? run.id }} · {{ run.id }}</option></select></label><button class="btn btn-sm btn-outline mb-1" :disabled="loading" @click="emit('refresh')">Refresh workflow</button><span class="mb-3 text-[10px] font-mono" :class="stale ? 'text-warning' : 'text-success'">{{ stale ? 'Stale or unverified observation' : 'Current worker observation' }}</span><time class="console-muted mb-3 font-mono text-[10px]">{{ observedAt || 'No worker observation' }}</time></div>
        <p v-if="error" class="text-xs text-error" role="alert">{{ error }} Previous observations may be stale.</p>
        <div class="flex gap-2"><button class="btn btn-ghost btn-xs" :disabled="offset === 0 || loading" @click="emit('page', Math.max(0, offset - 25))">Previous executions</button><button class="btn btn-ghost btn-xs" :disabled="next == null || loading" @click="emit('page', next!)">Next executions</button></div>
      </section>
</template>
