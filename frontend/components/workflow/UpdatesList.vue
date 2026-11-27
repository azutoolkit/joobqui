<script setup lang="ts">
import { MessageSquareReply } from 'lucide-vue-next'
import type { WorkflowUpdate } from '~/types/workflow'
import { formatDateTime } from '~/utils/format'
import { rejectionText } from '~/utils/workflowLifecycle'

/** The updates sent to this run, oldest first, with what each came to. */
defineProps<{ updates: WorkflowUpdate[] }>()
</script>

<template>
  <EmptyState v-if="updates.length === 0" :icon="MessageSquareReply" title="No updates" description="Updates sent to this run, and their outcomes, are listed here." />
  <ol v-else class="grid gap-3" data-testid="updates-list">
    <li v-for="u in updates" :key="u.id" class="rounded-lg border p-3" :data-testid="`update-${u.id}`" :data-status="u.status">
      <div class="flex flex-wrap items-center gap-2">
        <StatusBadge :status="u.status" />
        <span class="font-medium">{{ u.name }}</span>
        <span class="font-mono text-xs text-muted-foreground">{{ u.id }}</span>
        <span class="ml-auto text-xs text-muted-foreground">{{ formatDateTime(u.closed_at ?? u.accepted_at ?? 0) }}</span>
      </div>
      <p v-if="u.status === 'rejected'" class="mt-2 text-sm"><span class="font-medium">{{ rejectionText(u.reason) }}</span> <span v-if="u.message" class="text-muted-foreground">{{ u.message }}</span></p>
      <p v-else-if="u.status === 'failed'" class="mt-2 text-sm text-danger"><span class="font-medium">{{ u.error?.type }}</span>: {{ u.error?.message }}</p>
      <p v-else-if="u.status === 'accepted'" class="mt-2 text-sm text-muted-foreground">Still running.</p>
      <div class="mt-2 grid gap-3 md:grid-cols-2">
        <details v-if="u.input != null"><summary class="cursor-pointer text-xs text-muted-foreground">Input</summary><JsonViewer :value="u.input" max-height="10rem" /></details>
        <details v-if="u.result != null"><summary class="cursor-pointer text-xs text-muted-foreground">Result</summary><JsonViewer :value="u.result" max-height="10rem" /></details>
      </div>
    </li>
  </ol>
</template>
