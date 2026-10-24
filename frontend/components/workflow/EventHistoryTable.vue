<script setup lang="ts">
import { Search } from 'lucide-vue-next'
import type { HistoryEvent } from '~/types/workflow'
import { formatDateTime } from '~/utils/format'
import { eventLabel, eventNote } from '~/utils/workflowOps'

const props = defineProps<{ events: HistoryEvent[]; activeSeq: number | null; stepFilter: string | null }>()
const emit = defineEmits<{ select: [seq: number]; 'update:stepFilter': [value: string | null] }>()

const query = ref('')
const open = ref(new Set<number>())
const visible = computed(() => {
  const q = query.value.trim().toLowerCase()
  return props.events.filter((e) => (!props.stepFilter || e.step_id === props.stepFilter) && (!q || `${e.type} ${e.step_id ?? ''} ${JSON.stringify(e.data ?? {})}`.toLowerCase().includes(q)))
})
const toggle = (seq: number) => {
  const next = new Set(open.value)
  next.has(seq) ? next.delete(seq) : next.add(seq)
  open.value = next
}
</script>

<template>
  <div class="space-y-3">
    <div class="flex flex-wrap items-center gap-2">
      <div class="relative">
        <Search class="pointer-events-none absolute left-2.5 top-2.5 size-4 text-muted-foreground" aria-hidden="true" />
        <Input v-model="query" class="w-64 pl-8" placeholder="Filter events and payloads" aria-label="Filter events" />
      </div>
      <Badge v-if="stepFilter" variant="muted" class="font-mono">{{ stepFilter }}
        <button type="button" class="ml-1 hover:text-foreground" aria-label="Clear step filter" @click="emit('update:stepFilter', null)">×</button>
      </Badge>
      <span class="ml-auto text-xs text-muted-foreground">{{ visible.length }} of {{ events.length }} events</span>
    </div>

    <!-- Narrow screens: one stacked card per event instead of a squeezed table. -->
    <ol class="space-y-2 sm:hidden" aria-label="Events">
      <li v-for="e in visible" :key="`m-${e.seq}-${e.data?.optimistic ? 'p' : 'r'}`" class="rounded-lg border p-3" :class="activeSeq === e.seq && 'bg-accent'">
        <div class="flex items-start justify-between gap-2">
          <button type="button" class="text-left text-sm font-medium underline-offset-2 hover:underline" @click="emit('select', e.seq)"><span class="mr-1.5 font-mono text-xs text-muted-foreground tabular-nums">#{{ e.seq }}</span>{{ eventLabel(e.type) }}</button>
          <Button v-if="e.data && Object.keys(e.data).length" variant="ghost" size="sm" :aria-expanded="open.has(e.seq)" :aria-label="`${open.has(e.seq) ? 'Hide' : 'Show'} payload of event ${e.seq}`" @click="toggle(e.seq)">{{ open.has(e.seq) ? 'Hide' : 'Payload' }}</Button>
        </div>
        <Badge v-if="isTrimmed(e)" variant="muted" class="mt-1" aria-label="payload shortened, loading the full one">trimmed</Badge>
        <p v-if="eventNote(e)" class="mt-1 text-xs text-muted-foreground">{{ eventNote(e) }}</p>
        <p class="mt-1 flex flex-wrap items-center gap-x-2 font-mono text-xs text-muted-foreground"><span v-if="e.step_id">{{ e.step_id }}<template v-if="e.attempt"> · {{ e.attempt }}</template></span><time :datetime="new Date(e.ts).toISOString()">{{ formatDateTime(e.ts) }}</time></p>
        <JsonViewer v-if="open.has(e.seq)" class="mt-2" :value="e.data" max-height="14rem" />
      </li>
    </ol>

    <Card class="hidden py-0 sm:block">
      <Table>
        <TableHeader><TableRow class="hover:bg-transparent"><TableHead class="w-16">#</TableHead><TableHead>Event</TableHead><TableHead>Step</TableHead><TableHead class="hidden sm:table-cell">Time</TableHead><TableHead class="w-24" /></TableRow></TableHeader>
        <TableBody>
          <template v-for="e in visible" :key="`${e.seq}-${e.data?.optimistic ? 'p' : 'r'}`">
            <TableRow :data-state="activeSeq === e.seq ? 'selected' : undefined">
              <TableCell class="font-mono text-xs text-muted-foreground tabular-nums">{{ e.seq }}</TableCell>
              <TableCell>
                <button type="button" class="font-medium underline-offset-2 hover:underline" :title="`Show the workflow as of event ${e.seq}`" @click="emit('select', e.seq)">{{ eventLabel(e.type) }}</button>
                <Badge v-if="e.data?.optimistic" variant="warning" class="ml-2">pending</Badge>
                <Badge v-if="isTrimmed(e)" variant="muted" class="ml-2" title="This payload was shortened on the live stream; the full one is being loaded" aria-label="payload shortened, loading the full one">trimmed</Badge>
                <div v-if="eventNote(e)" class="text-xs text-muted-foreground">{{ eventNote(e) }}</div>
              </TableCell>
              <TableCell class="font-mono text-xs">{{ e.step_id ?? '—' }}<span v-if="e.attempt" class="text-muted-foreground"> · {{ e.attempt }}</span></TableCell>
              <TableCell class="hidden font-mono text-xs text-muted-foreground sm:table-cell">{{ formatDateTime(e.ts) }}</TableCell>
              <TableCell class="text-right"><Button v-if="e.data && Object.keys(e.data).length" variant="ghost" size="sm" :aria-expanded="open.has(e.seq)" :aria-controls="`payload-${e.seq}`" :aria-label="`${open.has(e.seq) ? 'Hide' : 'Show'} payload of event ${e.seq}`" @click="toggle(e.seq)">{{ open.has(e.seq) ? 'Hide' : 'Payload' }}</Button></TableCell>
            </TableRow>
            <TableRow v-if="open.has(e.seq)" :id="`payload-${e.seq}`" class="hover:bg-transparent"><TableCell colspan="5"><JsonViewer :value="e.data" max-height="14rem" /></TableCell></TableRow>
          </template>
        </TableBody>
      </Table>
      <EmptyState v-if="visible.length === 0" class="m-4" title="No matching events" />
    </Card>
    <EmptyState v-if="visible.length === 0" class="sm:hidden" title="No matching events" />
  </div>
</template>
