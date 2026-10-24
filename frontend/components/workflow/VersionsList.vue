<script setup lang="ts">
import { Layers3 } from 'lucide-vue-next'

/** The version each declared change was fixed at for this run: code that branches on a change keeps its branch for the run’s whole life. */
const props = defineProps<{ versions: Record<string, number>; defHash: string }>()
const entries = computed(() => Object.entries(props.versions).sort(([a], [b]) => a.localeCompare(b)))
</script>

<template>
  <div class="space-y-3">
    <p class="text-sm text-muted-foreground">Definition <span class="font-mono text-foreground" :title="defHash">{{ defHash.slice(0, 12) }}</span></p>
    <EmptyState v-if="entries.length === 0" :icon="Layers3" title="No versioned changes" description="This run has not passed a versioned change in its definition." />
    <table v-else class="w-full max-w-xl text-sm" data-testid="versions-list">
      <caption class="sr-only">Versions fixed for this run</caption>
      <thead><tr class="text-left text-xs text-muted-foreground"><th scope="col" class="py-1 font-medium">Change</th><th scope="col" class="py-1 text-right font-medium">Version</th></tr></thead>
      <tbody>
        <tr v-for="[change, version] in entries" :key="change" class="border-t">
          <th scope="row" class="py-1.5 text-left font-mono text-xs font-normal">{{ change }}</th>
          <td class="py-1.5 text-right tabular-nums">v{{ version }}</td>
        </tr>
      </tbody>
    </table>
  </div>
</template>
