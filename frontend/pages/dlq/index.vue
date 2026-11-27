<script setup lang="ts">
import { Inbox, RotateCcw, Trash2 } from 'lucide-vue-next'
import { toast } from 'vue-sonner'
import type { BulkOutcome, DlqEntry } from '~/types/queue'
import { formatRelative, shortId } from '~/utils/format'
import { errorTone, traceOf } from '~/utils/stack-trace'

useHead({ title: 'Dead letters · JoobQ Console' })
const store = useQueueStore()
const workers = useWorkerStore()
const ns = useNamespaceFilter()
const now = useClock()
const { canOperate, operatorTitle } = useRole()
const inspected = ref<DlqEntry | null>(null)

onMounted(() => Promise.all([store.load(), workers.load(), store.loadDlq(true)]))
watchThrottled(() => store.dlqStale, (stale) => stale && store.bulk === null && void store.loadDlq(true), { throttle: 2000, trailing: true })

const filteredQueues = computed(() => store.queues.filter((q) => ns.matchesQueue(q.name)))
const visibleDlq = computed(() => store.dlq.filter((e) => ns.matchesQueue(e.queue)))
const ids = computed(() => [...store.selected])
const allSelected = computed(() => visibleDlq.value.length > 0 && store.selected.size === visibleDlq.value.length)
const some = computed(() => store.selected.size > 0 && !allSelected.value)

function report(verb: string, o: BulkOutcome) {
  const skipped = o.missing.length + o.unredrivable.length + o.conflicted.length
  const text = `${o.succeeded} ${verb}`
  if (skipped === 0) return void toast.success(text)
  toast.warning(`${text}, ${skipped} skipped`, { description: `${o.missing.length} already gone, ${o.unredrivable.length} cannot be re-driven, ${o.conflicted.length} changed meanwhile` })
}

async function run(verb: string, action: () => Promise<BulkOutcome>) {
  try {
    report(verb, await action())
  } catch (e) {
    toastFailure(`Could not finish: ${verb}`, e)
  }
}
const purgeOpen = ref(false)

// The exception class of each row (from the stored job's error) and the inspected job's whole trace.
const errorClass = (e: DlqEntry) => traceOf(e.job)?.errorClass ?? null
const inspectedTrace = computed(() => (inspected.value ? traceOf(inspected.value.job, inspected.value.error) : null))
</script>

<template>
  <PageHeader title="Dead letters" description="Jobs that ran out of retries.">
    <Select :model-value="store.dlqQueue ?? 'all'" @update:model-value="(v) => store.setDlqQueue(v === 'all' ? null : String(v))">
      <SelectTrigger class="w-44" aria-label="Filter by queue"><SelectValue /></SelectTrigger>
      <SelectContent><SelectItem value="all">All queues</SelectItem><SelectItem v-for="q in filteredQueues" :key="q.name" :value="q.name">{{ q.name }}</SelectItem></SelectContent>
    </Select>
    <ExportLinks kind="dlq" :queue="store.dlqQueue" />
    <Button variant="outline" :disabled="visibleDlq.length === 0 || store.bulk !== null || !canOperate" :title="operatorTitle" @click="purgeOpen = true"><Trash2 /> Purge all</Button>
  </PageHeader>

  <div v-if="store.bulk" class="space-y-1.5 rounded-lg border p-4" role="status" aria-live="polite">
    <div class="flex justify-between text-sm"><span>{{ store.bulk.label }}…</span><span class="tabular-nums">{{ store.bulk.done }} / {{ store.bulk.total }}</span></div>
    <Progress :model-value="(store.bulk.done / Math.max(store.bulk.total, 1)) * 100" aria-label="Bulk operation progress" />
  </div>

  <div v-if="store.selected.size > 0" class="flex flex-wrap items-center gap-2 rounded-lg border bg-accent/40 px-4 py-2" role="region" aria-label="Bulk actions">
    <span class="text-sm font-medium">{{ store.selected.size }} selected</span>
    <Button size="sm" :disabled="store.bulk !== null || !canOperate" :title="operatorTitle" @click="run('re-driven', () => store.redrive(ids))"><RotateCcw /> Re-drive</Button>
    <AlertDialog>
      <AlertDialogTrigger as-child><Button size="sm" variant="outline" :disabled="store.bulk !== null || !canOperate" :title="operatorTitle"><Trash2 /> Purge</Button></AlertDialogTrigger>
      <AlertDialogContent>
        <AlertDialogHeader><AlertDialogTitle>Purge {{ store.selected.size }} jobs?</AlertDialogTitle><AlertDialogDescription>They are deleted for good and cannot be re-driven afterwards.</AlertDialogDescription></AlertDialogHeader>
        <AlertDialogFooter><AlertDialogCancel>Keep them</AlertDialogCancel><AlertDialogAction @click="run('purged', () => store.purge(ids))">Purge</AlertDialogAction></AlertDialogFooter>
      </AlertDialogContent>
    </AlertDialog>
    <Button size="sm" variant="ghost" class="ml-auto" @click="store.selectAll(false)">Clear selection</Button>
  </div>

  <Card class="py-0">
    <Table>
      <TableHeader>
        <TableRow class="hover:bg-transparent">
          <TableHead class="w-10"><Checkbox :model-value="allSelected ? true : some ? 'indeterminate' : false" aria-label="Select all" @update:model-value="(v) => store.selectAll(v === true)" /></TableHead>
          <TableHead>Job</TableHead><TableHead>Queue</TableHead><TableHead>Error</TableHead><TableHead class="text-right">Failed</TableHead>
        </TableRow>
      </TableHeader>
      <TableBody>
        <template v-if="!store.dlqLoaded"><TableRow v-for="i in 5" :key="i"><TableCell v-for="j in 5" :key="j"><Skeleton class="h-5 w-full" /></TableCell></TableRow></template>
        <TableRow v-for="e in visibleDlq" v-else :key="e.jid" :data-state="store.selected.has(e.jid) ? 'selected' : undefined">
          <TableCell><Checkbox :model-value="store.selected.has(e.jid)" :aria-label="`Select ${e.jid}`" @update:model-value="store.toggle(e.jid)" /></TableCell>
          <TableCell><button type="button" class="font-mono text-xs underline-offset-2 hover:underline" @click="inspected = e">{{ shortId(e.jid, 12) }}</button><Badge v-if="!e.redrivable" variant="warning" class="ml-2">unreadable</Badge></TableCell>
          <TableCell>{{ e.queue }}</TableCell>
          <TableCell class="max-w-md">
            <button v-if="e.error" type="button" class="block max-w-full text-left underline-offset-2 hover:underline" :title="e.error" :data-testid="`dlq-error-${e.jid}`" @click="inspected = e">
              <span v-if="errorClass(e)" class="block truncate font-mono text-[11px] text-muted-foreground">{{ errorClass(e) }}</span>
              <Badge :variant="errorTone(e.error, e.redrivable)" class="max-w-full justify-start font-mono font-normal">
                <span class="size-1.5 shrink-0 rounded-full bg-current" aria-hidden="true" /><span class="truncate">{{ e.error }}</span>
              </Badge>
            </button>
            <span v-else class="text-muted-foreground">—</span>
          </TableCell>
          <TableCell class="text-right text-muted-foreground">{{ formatRelative(e.failed_at, now) }}</TableCell>
        </TableRow>
      </TableBody>
    </Table>
    <EmptyState v-if="store.dlqLoaded && visibleDlq.length === 0" class="m-4" :icon="Inbox" title="Nothing here" description="No dead jobs. Failures that exhaust their retries land here." />
  </Card>
  <div v-if="store.dlqCursor" class="flex justify-center"><Button variant="outline" :disabled="store.dlqLoading" @click="store.loadDlq(false)">Load more</Button></div>

  <Sheet :open="inspected !== null" @update:open="(v) => !v && (inspected = null)">
    <SheetContent class="sm:max-w-2xl">
      <SheetHeader class="p-4 pr-12"><SheetTitle class="font-mono text-sm">{{ inspected?.jid }}</SheetTitle><SheetDescription>{{ inspected?.queue }}<template v-if="inspected"> · failed {{ formatRelative(inspected.failed_at, now) }}</template></SheetDescription></SheetHeader>
      <div v-if="inspected" class="flex-1 space-y-4 overflow-auto px-4 pb-4">
        <StackTrace v-if="inspectedTrace" :trace="inspectedTrace" :tone="errorTone(inspected.error, inspected.redrivable)" />
        <div>
          <p class="mb-1 text-xs font-medium text-muted-foreground">Stored job (secret-looking values masked)</p>
          <JsonViewer :value="inspected.job" max-height="40vh" />
        </div>
        <Button :disabled="!inspected.redrivable || !canOperate" :title="operatorTitle" @click="run('re-driven', () => store.redrive([inspected!.jid])).then(() => (inspected = null))"><RotateCcw /> Re-drive</Button>
      </div>
    </SheetContent>
  </Sheet>

  <AlertDialog v-model:open="purgeOpen">
    <AlertDialogContent>
      <AlertDialogHeader><AlertDialogTitle>Purge every dead job{{ store.dlqQueue ? ` in ${store.dlqQueue}` : '' }}?</AlertDialogTitle><AlertDialogDescription>This deletes them on the server, including ones not loaded on this page. It cannot be undone.</AlertDialogDescription></AlertDialogHeader>
      <AlertDialogFooter><AlertDialogCancel>Keep them</AlertDialogCancel><AlertDialogAction @click="run('purged', () => store.purgeAll(store.dlqQueue))">Purge all</AlertDialogAction></AlertDialogFooter>
    </AlertDialogContent>
  </AlertDialog>
</template>
