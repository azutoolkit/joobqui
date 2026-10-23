<script setup lang="ts">
import { Loader2 } from 'lucide-vue-next'
import type { UpdateOutcome } from '~/types/workflowFeatures'
import { rejectionText } from '~/utils/workflowLifecycle'

/** What became of an update: its result, why it was rejected, how it failed, or that it is still running. */
defineProps<{ outcome: UpdateOutcome; waiting?: boolean }>()
</script>

<template>
  <div class="space-y-2" data-testid="update-outcome" :data-status="outcome.status" role="status">
    <div class="flex flex-wrap items-center gap-2">
      <StatusBadge :status="outcome.status" />
      <span class="font-mono text-xs text-muted-foreground">{{ outcome.name }} · {{ outcome.update_id }}</span>
    </div>
    <template v-if="outcome.status === 'completed'">
      <p class="text-xs text-muted-foreground">Result</p>
      <JsonViewer :value="outcome.result" max-height="12rem" />
    </template>
    <div v-else-if="outcome.status === 'rejected'" class="rounded-lg border border-warning/40 bg-warning/10 px-3 py-2 text-sm">
      <p class="font-medium">{{ rejectionText(outcome.reason) }}</p>
      <p v-if="outcome.message" class="text-muted-foreground" data-testid="update-message">{{ outcome.message }}</p>
      <p v-if="outcome.reason" class="mt-1 font-mono text-xs text-muted-foreground">{{ outcome.reason }}</p>
    </div>
    <div v-else-if="outcome.status === 'failed'" class="rounded-lg border border-danger/40 bg-danger/10 px-3 py-2 text-sm" role="alert">
      <p class="font-medium text-danger">{{ outcome.error?.type ?? 'failed' }}</p>
      <p>{{ outcome.error?.message }}</p>
      <p v-if="outcome.error?.type === 'workflow_closed'" class="mt-1 text-muted-foreground">The run ended before the update finished.</p>
    </div>
    <p v-else class="flex items-center gap-2 rounded-lg border border-active/40 bg-active/10 px-3 py-2 text-sm">
      <Loader2 class="size-4 shrink-0 animate-spin motion-reduce:animate-none" aria-hidden="true" />
      <span>No answer within the wait. The update is recorded and still running<template v-if="waiting">; asking again…</template><template v-else>.</template></span>
    </p>
  </div>
</template>
