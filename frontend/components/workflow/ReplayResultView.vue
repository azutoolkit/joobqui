<script setup lang="ts">
import { CheckCircle2, XCircle } from 'lucide-vue-next'
import type { ReplayResult } from '~/types/workflowFeatures'
import { DIVERGENCE_LABEL, replayVerdict } from '~/utils/workflowLifecycle'

/** What a replay found: matches the recording, or where the deployed code decides differently, with both events side by side. */
defineProps<{ result: ReplayResult }>()
</script>

<template>
  <div class="space-y-3" data-testid="replay-result">
    <div class="flex items-start gap-2 rounded-lg border px-3 py-2 text-sm" :class="result.ok ? 'border-success/40 bg-success/10' : 'border-danger/40 bg-danger/10'" :role="result.ok ? 'status' : 'alert'">
      <component :is="result.ok ? CheckCircle2 : XCircle" class="mt-0.5 size-4 shrink-0" :class="result.ok ? 'text-success' : 'text-danger'" aria-hidden="true" />
      <div>
        <p class="font-medium" data-testid="replay-verdict">{{ result.ok ? 'No difference' : 'Divergence found' }}</p>
        <p class="text-muted-foreground">{{ replayVerdict(result) }}</p>
      </div>
    </div>
    <dl v-if="result.divergence" class="grid grid-cols-2 gap-x-4 gap-y-1 text-xs sm:grid-cols-4" data-testid="divergence">
      <div><dt class="text-muted-foreground">Event</dt><dd class="font-mono tabular-nums">#{{ result.divergence.seq }}</dd></div>
      <div><dt class="text-muted-foreground">Position</dt><dd class="font-mono tabular-nums">{{ result.divergence.index }}</dd></div>
      <div class="col-span-2"><dt class="text-muted-foreground">Kind</dt><dd><Badge variant="danger">{{ result.divergence.kind }}</Badge> <span class="text-muted-foreground">{{ DIVERGENCE_LABEL[result.divergence.kind] }}</span></dd></div>
      <div class="col-span-full"><dt class="text-muted-foreground">Reason</dt><dd data-testid="divergence-reason">{{ result.divergence.reason }}</dd></div>
    </dl>
    <div v-if="result.divergence" class="grid gap-3 md:grid-cols-2">
      <div>
        <p class="mb-1 text-xs font-medium text-muted-foreground">Recorded in the history</p>
        <JsonViewer v-if="result.divergence.recorded" :value="result.divergence.recorded" max-height="14rem" />
        <p v-else class="rounded-lg border border-dashed px-3 py-2 text-xs text-muted-foreground">Nothing was recorded at this point.</p>
      </div>
      <div>
        <p class="mb-1 text-xs font-medium text-muted-foreground">Expected by the code now</p>
        <JsonViewer v-if="result.divergence.expected" :value="result.divergence.expected" max-height="14rem" />
        <p v-else class="rounded-lg border border-dashed px-3 py-2 text-xs text-muted-foreground">The code would not do anything here.</p>
      </div>
    </div>
  </div>
</template>
