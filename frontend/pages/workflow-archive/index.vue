<script setup lang="ts">
import { Archive, TriangleAlert } from 'lucide-vue-next'
import { formatDateTime, formatRelative } from '~/utils/format'
import { ARCHIVE_OFF_TEXT, formatByteSize } from '~/utils/workflowOps'

useHead({ title: 'Workflow archive · JoobQ Console' })
const store = useWorkflowArchiveStore()
const attrs = useWorkflowAttributeStore()
const ns = useNamespaceFilter()
const { supports } = useCapabilities()
const router = useRouter()
const now = useClock()

onMounted(() => {
  if (!supports('workflow_archive')) return
  void store.loadList()
  void attrs.loadRetention()
})

const visibleItems = computed(() => store.items.filter((item) => ns.matchesWorkflow({ id: item.id })))
const archive = computed(() => attrs.retention?.archive ?? null)
const open = (id: string) => router.push(`/workflow-archive/${encodeURIComponent(id)}`)
const off = computed(() => !supports('workflow_archive') || store.notConfigured)
</script>

<template>
  <PageHeader title="Workflow archive" :description="off ? undefined : 'Finished runs exported before retention deleted them. Read only: an archived run is never restored.'" />

  <EmptyState v-if="off" :icon="Archive" :title="supports('workflow_archive') ? 'No archive is configured' : 'The workflow archive is not available on this server'" :description="ARCHIVE_OFF_TEXT" data-testid="archive-off" />
  <template v-else>
    <p v-if="archive && archive.configured_cluster && !archive.configured_here" class="flex items-start gap-2 rounded-lg border border-warning/40 bg-warning/10 px-4 py-3 text-sm" role="alert" data-testid="archive-skipped">
      <TriangleAlert class="mt-0.5 size-4 shrink-0 text-warning" aria-hidden="true" />
      <span>Another instance has an archive but this one has none, so retention passes on this instance are skipped: nothing is deleted here. Set JOOBQUI_WORKFLOW_ARCHIVE_DIR on this instance too ({{ archive.skipped_passes }} {{ archive.skipped_passes === 1 ? 'pass' : 'passes' }} skipped so far).</span>
    </p>
    <section v-if="archive && archive.configured_here" class="grid gap-3 rounded-xl border p-4 text-sm sm:grid-cols-2 lg:grid-cols-4" aria-label="Archive status" data-testid="archive-status">
      <div><p class="text-xs text-muted-foreground">Archived by retention</p><p class="text-lg font-semibold tabular-nums">{{ archive.archived_total }}</p></div>
      <div><p class="text-xs text-muted-foreground">Files now</p><p class="text-lg font-semibold tabular-nums">{{ archive.runs ?? 'unknown' }}</p><p class="text-xs text-muted-foreground">at most {{ archive.max_runs ?? '?' }}; the oldest go first</p></div>
      <div><p class="text-xs text-muted-foreground">Largest run kept</p><p class="text-lg font-semibold tabular-nums">{{ archive.max_bytes === null ? 'unknown' : formatByteSize(archive.max_bytes) }}</p><p class="text-xs text-muted-foreground">a larger run stays in Redis</p></div>
      <div>
        <p class="text-xs text-muted-foreground">New archives</p>
        <p class="text-lg font-semibold">{{ archive.redacted ? 'Redacted' : 'With payloads' }}</p>
        <p class="text-xs text-muted-foreground">{{ archive.redacted ? 'payloads removed: they cannot be replayed' : 'they can be replayed' }}</p>
      </div>
    </section>

    <div v-if="archive && archive.failures > 0" class="space-y-2 rounded-lg border border-warning/40 bg-warning/10 px-4 py-3 text-sm" role="alert" data-testid="archive-failure-list">
      <p class="flex items-center gap-2 font-medium"><TriangleAlert class="size-4 text-warning" aria-hidden="true" /> {{ archive.failures }} {{ archive.failures === 1 ? 'run was' : 'runs were' }} left in place because archiving failed</p>
      <p class="text-muted-foreground">Retention keeps a run it cannot archive. A run over the size limit is reported once and kept until someone deletes it by hand; a growing count is a reason to raise JOOBQUI_WORKFLOW_ARCHIVE_MAX_BYTES or to look at the run.</p>
      <ul v-if="archive.recent_failures.length" class="space-y-1" aria-label="Recent archive failures">
        <li v-for="f in archive.recent_failures" :key="`${f.id}-${f.at}`" class="rounded-md border bg-background/60 px-2 py-1 text-xs">
          <NuxtLink :to="`/workflows/${encodeURIComponent(f.id)}`" class="font-mono underline-offset-2 hover:underline">{{ f.id }}</NuxtLink>
          <span class="text-muted-foreground"> · {{ formatRelative(f.at, now) }} · </span>{{ f.message }}
        </li>
      </ul>
    </div>

    <p v-if="store.listError" class="rounded-lg border border-danger/40 bg-danger/10 px-4 py-3 text-sm text-danger" role="alert">{{ store.listError }}</p>
    <Skeleton v-if="!store.listLoaded && !store.listError" class="h-60" />
    <EmptyState v-else-if="store.listLoaded && visibleItems.length === 0" :icon="Archive" :title="ns.isFiltered.value ? 'No archived runs match the active filter' : 'Nothing archived yet'" :description="ns.isFiltered.value ? 'Clear the team or worker filter to see all archived workflow runs.' : 'Runs are written here when retention deletes them.'" />
    <Card v-else-if="store.listLoaded" class="py-0">
      <Table>
        <TableHeader>
          <TableRow class="hover:bg-transparent"><TableHead>Run</TableHead><TableHead>Archived</TableHead><TableHead class="text-right">Size</TableHead></TableRow>
        </TableHeader>
        <TableBody>
          <TableRow v-for="item in visibleItems" :key="item.id" class="cursor-pointer" :class="item.unreadable && 'cursor-default'" :data-testid="`archived-${item.id}`" @click="!item.unreadable && open(item.id)">
            <TableCell v-if="item.unreadable" class="max-w-0 font-mono text-xs" :data-testid="`damaged-${item.id}`">
              <span class="block truncate text-danger" :title="item.id">{{ item.id }}</span>
              <Badge variant="danger" class="mt-1">damaged</Badge> <span class="text-muted-foreground">its header cannot be read</span>
            </TableCell>
            <TableCell v-else class="max-w-0 font-mono text-xs">
              <NuxtLink :to="`/workflow-archive/${encodeURIComponent(item.id)}`" class="block truncate font-medium hover:underline" :title="item.id" @click.stop>{{ item.id }}</NuxtLink>
            </TableCell>
            <TableCell class="whitespace-nowrap text-muted-foreground" :title="formatDateTime(item.archived_at)">{{ formatRelative(item.archived_at, now) }}</TableCell>
            <TableCell class="text-right font-mono text-xs tabular-nums">{{ formatByteSize(item.bytes) }}</TableCell>
          </TableRow>
        </TableBody>
      </Table>
    </Card>
    <div v-if="store.cursor" class="flex justify-center">
      <Button variant="outline" :disabled="store.listLoading" @click="store.loadList(false)">Load more</Button>
    </div>
    <p class="text-xs text-muted-foreground">
      The archive is a directory on the disk of the instance that runs retention; with several instances each keeps its own files.
      Live pages never fall back to it, and an archived run cannot be searched or restored.
    </p>
  </template>
</template>
