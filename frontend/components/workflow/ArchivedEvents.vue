<script setup lang="ts">
import type { HistoryEvent } from '~/types/workflow'
import { formatDateTime } from '~/utils/format'
import { eventLabel, eventNote, formatByteSize, showTruncated, truncatedSize } from '~/utils/workflowOps'

/** The events of an archived run, as far as they have been read. A value the server cut because it was too large is said so. */
const props = defineProps<{ events: HistoryEvent[]; total: number; hasMore: boolean; loading: boolean }>()
const emit = defineEmits<{ more: [] }>()

const open = ref(new Set<number>())
const toggle = (seq: number) => {
  const next = new Set(open.value)
  next.has(seq) ? next.delete(seq) : next.add(seq)
  open.value = next
}
const hasData = (e: HistoryEvent) => !!e.data && Object.keys(e.data).length > 0
/** The whole payload was cut: the server sends `{"$truncated": <bytes>}` in its place. */
const wholeSize = (e: HistoryEvent) => truncatedSize(e.data)
const shown = (e: HistoryEvent) => showTruncated(e.data)
const anyCut = (e: HistoryEvent) => wholeSize(e) !== null || shown(e).any
const summary = computed(() => `${props.events.length} of ${props.total} events`)
</script>

<template>
  <div class="space-y-3">
    <p class="text-xs text-muted-foreground" role="status" data-testid="archived-event-count">{{ summary }}</p>
    <ol class="divide-y rounded-xl border" aria-label="Archived events">
      <li v-for="e in events" :key="e.seq" class="px-3 py-2 text-sm" :data-testid="`archived-event-${e.seq}`">
        <div class="flex flex-wrap items-center gap-x-2 gap-y-1">
          <span class="font-mono text-xs text-muted-foreground tabular-nums">#{{ e.seq }}</span>
          <span class="font-medium">{{ eventLabel(e.type) }}</span>
          <Badge v-if="e.step_id" variant="muted" class="font-mono">{{ e.step_id }}<template v-if="e.attempt"> · {{ e.attempt }}</template></Badge>
          <Badge v-if="anyCut(e)" variant="warning" :title="wholeSize(e) !== null ? `The server did not send this payload: it is ${formatByteSize(wholeSize(e)!)}` : 'A value in this payload was too large and was not sent'">too large to show</Badge>
          <span class="ml-auto flex items-center gap-2">
            <time class="font-mono text-xs text-muted-foreground" :datetime="new Date(e.ts).toISOString()">{{ formatDateTime(e.ts) }}</time>
            <Button v-if="hasData(e)" variant="ghost" size="sm" :aria-expanded="open.has(e.seq)" :aria-label="`${open.has(e.seq) ? 'Hide' : 'Show'} payload of event ${e.seq}`" @click="toggle(e.seq)">{{ open.has(e.seq) ? 'Hide' : 'Payload' }}</Button>
          </span>
        </div>
        <p v-if="eventNote(e)" class="mt-0.5 text-xs text-muted-foreground">{{ eventNote(e) }}</p>
        <template v-if="open.has(e.seq)">
          <p v-if="wholeSize(e) !== null" class="mt-2 rounded-lg border border-dashed px-3 py-2 text-xs text-muted-foreground" :data-testid="`too-large-${e.seq}`">
            This payload is too large to show ({{ formatByteSize(wholeSize(e)!) }}); the server sends only its size.
          </p>
          <JsonViewer v-else class="mt-2" :value="shown(e).value" max-height="14rem" />
        </template>
      </li>
      <li v-if="events.length === 0" class="px-3 py-6 text-sm text-muted-foreground">No events were kept for this run.</li>
    </ol>
    <div v-if="hasMore" class="flex justify-center">
      <Button variant="outline" :disabled="loading" data-testid="more-events" @click="emit('more')">Load more events</Button>
    </div>
  </div>
</template>
