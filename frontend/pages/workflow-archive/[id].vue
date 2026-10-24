<script setup lang="ts">
import { Archive, ArrowLeft, EyeOff, GitCompare, History } from 'lucide-vue-next'
import { toast } from 'vue-sonner'
import type { ReplayResult } from '~/types/workflowFeatures'
import { formatDateTime, shortId } from '~/utils/format'
import { archiveReplayFailure, ARCHIVE_OFF_TEXT } from '~/utils/workflowOps'

const route = useRoute()
const store = useWorkflowArchiveStore()
const { supports } = useCapabilities()
const { canOperate, operatorTitle } = useRole()
const id = computed(() => String(route.params.id)) // vue-router has already decoded it
useHead(() => ({ title: `${shortId(id.value, 16)} · Workflow archive · JoobQ Console` }))

onMounted(() => supports('workflow_archive') && store.open(id.value))
onBeforeUnmount(() => store.close())
watch(id, (next) => {
  replayOpen.value = false
  if (supports('workflow_archive')) void store.open(next)
})

const run = computed(() => store.run)
const replayBlock = computed(() => operatorTitle.value ?? (run.value?.redacted ? 'This copy was archived without payloads, so it cannot be replayed' : undefined))

// ---- replay from the archive: like a live replay, against the definition registered now ----------------------------
const replayOpen = ref(false)
const replaying = ref(false)
const result = ref<ReplayResult | null>(null)
const failure = ref<{ title: string; description: string } | null>(null)
async function replay() {
  replayOpen.value = true
  result.value = null
  failure.value = null
  replaying.value = true
  try {
    result.value = await store.replay(id.value)
  } catch (e) {
    failure.value = archiveReplayFailure(e)
    toast.error(failure.value.title)
  } finally {
    replaying.value = false
  }
}
</script>

<template>
  <NuxtLink to="/workflow-archive" class="inline-flex items-center gap-1 text-sm text-muted-foreground hover:text-foreground"><ArrowLeft class="size-4" /> Workflow archive</NuxtLink>

  <EmptyState v-if="!supports('workflow_archive')" :icon="Archive" title="The workflow archive is not available on this server" :description="ARCHIVE_OFF_TEXT" />
  <EmptyState v-else-if="store.missing" :icon="Archive" title="No archived copy of this run" :description="`Nothing is archived under ${id}. Retention archives a run just before it deletes it; a run still in Redis is on the Workflows page.`">
    <NuxtLink :to="`/workflows/${encodeURIComponent(id)}`"><Button variant="outline">Look among live workflows</Button></NuxtLink>
  </EmptyState>
  <EmptyState v-else-if="store.unreadable" :icon="Archive" title="This archived run cannot be read" description="The file is damaged or unreadable. Trying again will not help; ask whoever runs the server to look at the archive directory." data-testid="unreadable" />
  <EmptyState v-else-if="store.runError && !run" title="Could not load this archived run" :description="store.runError"><Button variant="outline" @click="store.open(id)">Try again</Button></EmptyState>
  <div v-else-if="!run" class="space-y-4"><Skeleton class="h-10 w-72" /><Skeleton class="h-60" /></div>

  <template v-else>
    <PageHeader :title="run.summary.name">
      <Badge variant="muted"><Archive /> archived</Badge>
      <StatusBadge :status="run.summary.status" />
      <Badge v-if="run.redacted" variant="warning" data-testid="redacted-badge"><EyeOff /> redacted</Badge>
      <Button variant="outline" size="sm" :disabled="!canOperate || run.redacted" :title="replayBlock" data-testid="replay-archive" @click="replay"><History /> Replay from archive</Button>
    </PageHeader>
    <dl class="-mt-3 grid grid-cols-2 gap-x-6 gap-y-1 text-xs sm:grid-cols-4" data-testid="archive-meta">
      <div class="min-w-0"><dt class="text-muted-foreground">Run id</dt><dd class="truncate font-mono" :title="run.id">{{ run.id }}</dd></div>
      <div class="min-w-0"><dt class="text-muted-foreground">Definition</dt><dd class="truncate font-mono" :title="run.summary.def_hash">{{ run.summary.def_hash.slice(0, 12) }}</dd></div>
      <div><dt class="text-muted-foreground">Started</dt><dd>{{ run.summary.started_at ? formatDateTime(run.summary.started_at) : '—' }}</dd></div>
      <div><dt class="text-muted-foreground">Closed</dt><dd>{{ run.summary.closed_at ? formatDateTime(run.summary.closed_at) : '—' }}</dd></div>
      <div><dt class="text-muted-foreground">Archived</dt><dd>{{ formatDateTime(run.archived_at) }}</dd></div>
      <div><dt class="text-muted-foreground">Run</dt><dd>{{ run.summary.run }}</dd></div>
      <div><dt class="text-muted-foreground">Events</dt><dd class="tabular-nums">{{ run.summary.events }}</dd></div>
      <div v-if="run.summary.continued_to" class="min-w-0"><dt class="text-muted-foreground">Continued as</dt><dd class="truncate font-mono" :title="run.summary.continued_to">{{ run.summary.continued_to }}</dd></div>
    </dl>

    <p v-if="run.redacted" class="flex items-start gap-2 rounded-lg border border-warning/40 bg-warning/10 px-4 py-3 text-sm" role="note" data-testid="redacted-note">
      <EyeOff class="mt-0.5 size-4 shrink-0 text-warning" aria-hidden="true" />
      <span>This copy was archived with its payloads removed: events keep their shape but secret-looking keys and error texts are masked, and the final state holds no inputs or outputs. A redacted copy cannot be replayed.</span>
    </p>
    <p v-if="store.runError" class="rounded-lg border border-danger/40 bg-danger/10 px-4 py-3 text-sm text-danger" role="alert">{{ store.runError }}</p>

    <section class="space-y-2" aria-labelledby="final-state">
      <h2 id="final-state" class="text-sm font-semibold">Final state</h2>
      <EmptyState v-if="!run.detail" title="No final state was kept" description="This copy holds only the events below." data-testid="no-detail" />
      <template v-else>
        <p v-if="run.detail.failure" class="rounded-lg border border-danger/40 bg-danger/10 px-4 py-3 text-sm" role="alert"><span class="font-medium text-danger">{{ run.detail.failure.type }}</span>: {{ run.detail.failure.message }}</p>
        <Card class="py-0">
          <Table>
            <TableHeader><TableRow class="hover:bg-transparent"><TableHead>Step</TableHead><TableHead>Status</TableHead><TableHead class="hidden sm:table-cell">Activity</TableHead><TableHead class="hidden sm:table-cell">Attempts</TableHead></TableRow></TableHeader>
            <TableBody>
              <TableRow v-for="s in [...run.detail.steps, ...run.detail.compensations]" :key="s.id">
                <TableCell class="font-mono text-xs">{{ s.id }}</TableCell>
                <TableCell><StatusBadge :status="s.compensated ? 'compensated' : s.status" /></TableCell>
                <TableCell class="hidden font-mono text-xs text-muted-foreground sm:table-cell">{{ s.activity ?? s.signal ?? s.kind }}</TableCell>
                <TableCell class="hidden tabular-nums sm:table-cell">{{ s.attempt }}/{{ s.max_attempts }}</TableCell>
              </TableRow>
              <TableRow v-if="run.detail.steps.length === 0"><TableCell colspan="4" class="text-muted-foreground">No steps were kept.</TableCell></TableRow>
            </TableBody>
          </Table>
        </Card>
        <p class="text-xs text-muted-foreground">The final state never carries inputs, outputs, errors, signals or search attributes; read those from the events.</p>
      </template>
    </section>

    <section class="space-y-2" aria-labelledby="archived-events">
      <h2 id="archived-events" class="text-sm font-semibold">Events</h2>
      <ArchivedEvents :events="store.events" :total="store.total" :has-more="store.hasMore" :loading="store.eventsLoading" @more="store.loadMoreEvents" />
    </section>
  </template>

  <Dialog v-model:open="replayOpen">
    <DialogContent class="max-h-[90vh] overflow-y-auto sm:max-w-3xl">
      <DialogHeader><DialogTitle>Replay from the archive</DialogTitle><DialogDescription>Runs the archived history through the definition registered now. Nothing is changed.</DialogDescription></DialogHeader>
      <p v-if="replaying" class="text-sm text-muted-foreground" role="status">Replaying…</p>
      <div v-else-if="failure" class="rounded-lg border border-danger/40 bg-danger/10 px-3 py-2 text-sm" role="alert" data-testid="replay-failure">
        <p class="font-medium text-danger">{{ failure.title }}</p>
        <p>{{ failure.description }}</p>
      </div>
      <ReplayResultView v-else-if="result" :result="result" />
      <DialogFooter><Button variant="outline" :disabled="replaying" @click="replay"><GitCompare /> Replay again</Button></DialogFooter>
    </DialogContent>
  </Dialog>
</template>
