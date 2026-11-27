<script setup lang="ts">
import { Inbox, RotateCcw, Trash2 } from 'lucide-vue-next'
import { toast } from 'vue-sonner'
import type { JobInfo, JobOutcome } from '~/types/job'
import { formatRelative, shortId } from '~/utils/format'
import { describeOutcome } from '~/utils/job-outcome'

/** The jobs of the store's current list, with selection, bulk retry / delete and a payload viewer. Fill the store with `show()` first. */
const store = useJobStore()
const ns = useNamespaceFilter()
const now = useClock()
const { canOperate, operatorTitle } = useRole()
const inspected = ref<JobInfo | null>(null)

const visibleItems = computed(() => store.items.filter((j) => ns.matchesQueue(j.queue)))
const ids = computed(() => [...store.selected])
const allSelected = computed(() => visibleItems.value.length > 0 && store.selected.size === visibleItems.value.length)
const some = computed(() => store.selected.size > 0 && !allSelected.value)
const canRetry = computed(() => store.state === 'delayed' || store.state === 'retrying')
// A processing job is held by a worker, which would put it back: it cannot be deleted from here.
const canDelete = computed(() => store.state !== 'processing')
const busy = computed(() => store.bulk !== null)

function report(verb: string, o: JobOutcome) {
  const { text, skipped, detail } = describeOutcome(verb, o)
  skipped === 0 ? toast.success(text) : toast.warning(`${text}, ${skipped} skipped`, { description: detail })
}

async function run(verb: string, action: () => Promise<JobOutcome>) {
  try {
    report(verb, await action())
  } catch (e) {
    toastFailure(`Could not finish: ${verb}`, e)
  }
}

const when = (j: JobInfo) => (j.scheduled_at ? `runs ${formatRelative(j.scheduled_at, now.value)}` : '—')
</script>

<template>
  <div class="space-y-4">
    <p v-if="store.error" class="rounded-lg border border-danger/40 bg-danger/10 px-4 py-3 text-sm text-danger" role="alert">{{ store.error }}</p>

    <div v-if="store.bulk" class="space-y-1.5 rounded-lg border p-4" role="status" aria-live="polite">
      <div class="flex justify-between text-sm"><span>{{ store.bulk.label }}…</span><span class="tabular-nums">{{ store.bulk.done }} / {{ store.bulk.total }}</span></div>
      <Progress :model-value="(store.bulk.done / Math.max(store.bulk.total, 1)) * 100" aria-label="Bulk operation progress" />
    </div>

    <div v-if="store.selected.size > 0" class="flex flex-wrap items-center gap-2 rounded-lg border bg-accent/40 px-4 py-2" role="region" aria-label="Bulk actions">
      <span class="text-sm font-medium">{{ store.selected.size }} selected</span>
      <Button v-if="canRetry" size="sm" :disabled="busy || !canOperate" :title="operatorTitle" @click="run('retried', () => store.retry(ids))"><RotateCcw /> Run now</Button>
      <AlertDialog v-if="canDelete">
        <AlertDialogTrigger as-child><Button size="sm" variant="outline" :disabled="busy || !canOperate" :title="operatorTitle"><Trash2 /> Delete</Button></AlertDialogTrigger>
        <AlertDialogContent>
          <AlertDialogHeader><AlertDialogTitle>Delete {{ store.selected.size }} jobs?</AlertDialogTitle><AlertDialogDescription>They are removed from Redis for good.</AlertDialogDescription></AlertDialogHeader>
          <AlertDialogFooter><AlertDialogCancel>Keep them</AlertDialogCancel><AlertDialogAction @click="run('deleted', () => store.remove(ids))">Delete</AlertDialogAction></AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
      <Button size="sm" variant="ghost" class="ml-auto" @click="store.selectAll(false)">Clear selection</Button>
    </div>

    <Card class="py-0">
      <Table>
        <TableHeader>
          <TableRow class="hover:bg-transparent">
            <TableHead class="w-10"><Checkbox :model-value="allSelected ? true : some ? 'indeterminate' : false" aria-label="Select all" @update:model-value="(v) => store.selectAll(v === true)" /></TableHead>
            <TableHead>Job</TableHead><TableHead>Queue</TableHead><TableHead>Retries</TableHead><TableHead>Error</TableHead><TableHead class="text-right">When</TableHead>
          </TableRow>
        </TableHeader>
        <TableBody>
          <template v-if="!store.loaded"><TableRow v-for="i in 5" :key="i"><TableCell v-for="j in 6" :key="j"><Skeleton class="h-5 w-full" /></TableCell></TableRow></template>
          <TableRow v-for="j in visibleItems" v-else :key="j.jid" :data-state="store.selected.has(j.jid) ? 'selected' : undefined">
            <TableCell><Checkbox :model-value="store.selected.has(j.jid)" :aria-label="`Select ${j.jid}`" @update:model-value="store.toggle(j.jid)" /></TableCell>
            <TableCell>
              <button type="button" class="font-mono text-xs underline-offset-2 hover:underline" @click="inspected = j">{{ shortId(j.jid, 12) }}</button>
              <Badge v-if="j.truncated" variant="warning" class="ml-2">large</Badge>
            </TableCell>
            <TableCell>{{ j.queue }}</TableCell>
            <TableCell class="tabular-nums text-muted-foreground">{{ j.retries ?? '—' }}<template v-if="j.max_retries !== null"> / {{ j.max_retries }}</template></TableCell>
            <TableCell class="max-w-md truncate text-muted-foreground" :title="j.error ?? ''">{{ j.error ?? '—' }}</TableCell>
            <TableCell class="text-right text-muted-foreground">{{ when(j) }}</TableCell>
          </TableRow>
        </TableBody>
      </Table>
      <EmptyState v-if="store.loaded && visibleItems.length === 0" class="m-4" :icon="Inbox" title="Nothing here" :description="store.needsQueue ? 'Pick a queue to see its waiting jobs.' : 'No jobs in this state.'" />
    </Card>
    <p v-if="store.truncated" class="text-sm text-muted-foreground">Part of the delayed set was read without filling this page; load more to carry on.</p>
    <div v-if="store.cursor" class="flex justify-center"><Button variant="outline" :disabled="store.loading" @click="store.load(false)">Load more</Button></div>

    <Sheet :open="inspected !== null" @update:open="(v) => !v && (inspected = null)">
      <SheetContent>
        <SheetHeader class="p-4 pr-12"><SheetTitle class="font-mono text-sm">{{ inspected?.jid }}</SheetTitle><SheetDescription>{{ inspected?.queue }} · {{ inspected?.state }}</SheetDescription></SheetHeader>
        <div v-if="inspected" class="flex-1 space-y-3 overflow-auto px-4 pb-4">
          <p v-if="inspected.error" class="rounded-lg border border-danger/40 bg-danger/10 p-3 text-sm">{{ inspected.error }}</p>
          <p v-if="inspected.truncated" class="text-xs text-muted-foreground">This payload is {{ inspected.size }} bytes; large values are replaced by their size.</p>
          <JsonViewer :value="inspected.job" max-height="60vh" />
          <NuxtLink :to="`/jobs/${inspected.jid}`" class="text-sm underline-offset-2 hover:underline">Open the job page</NuxtLink>
        </div>
      </SheetContent>
    </Sheet>
  </div>
</template>
