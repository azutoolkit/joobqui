<script setup lang="ts">
import { GitBranch, Plus, Search } from 'lucide-vue-next'
import { toast } from 'vue-sonner'
import type { WorkflowStatus } from '~/types/workflow'
import { formatDuration, formatRelative, shortId } from '~/utils/format'
import { toggleSelected } from '~/utils/bulkWorkflows'
import { MAX_BULK_IDS } from '~/types/workflow'

useHead({ title: 'Workflows · JoobQ Console' })

const store = useWorkflowStore()
const { supports } = useCapabilities()
const router = useRouter()
const now = useClock()

const STATUSES: WorkflowStatus[] = ['running', 'completed', 'failed', 'terminated', 'cancelled', 'timed_out']
const route = useRoute()
const search = ref(store.filters.search)
const statusFromUrl = () => (STATUSES.includes(String(route.query.status) as WorkflowStatus) ? (String(route.query.status) as WorkflowStatus) : '')
store.filters.status = statusFromUrl()
const reload = () => void store.loadList(true)
// The URL is the source of truth for the status filter: the palette navigates to it, and the chips write to it.
watch(() => route.query.status, () => { if (statusFromUrl() !== store.filters.status) { store.filters.status = statusFromUrl(); reload() } })
const setStatus = (status: '' | WorkflowStatus) => router.replace({ query: { ...route.query, status: status || undefined } })

onMounted(reload)
watchDebounced(search, (v) => { store.filters.search = v; reload() }, { debounce: 300 })
// Burst-safe: reload at most every 2 s, and keep the user's place ("load more") out of it by only refreshing the first page.
watchThrottled(() => store.listStale, (stale) => stale && reload(), { throttle: 2000, trailing: true })

const duration = (w: { started_at: number; closed_at: number | null }) => formatDuration((w.closed_at ?? now.value) - w.started_at)
const open = (id: string) => router.push(`/workflows/${encodeURIComponent(id)}`)

const { canOperate, operatorTitle } = useRole()
// Bulk selection: ids of the loaded runs, at most what one call takes. Dropped when the filters change the list.
const selected = ref<Set<string>>(new Set())
const toggle = (id: string) => (selected.value = toggleSelected(selected.value, id))
const pageIds = computed(() => store.items.slice(0, MAX_BULK_IDS).map((w) => w.id))
const allSelected = computed(() => pageIds.value.length > 0 && pageIds.value.every((id) => selected.value.has(id)))
const selectAll = (on: boolean) => (selected.value = on ? new Set(pageIds.value) : new Set())
watch(() => [store.filters.status, store.filters.search], () => (selected.value = new Set()))
const bulkDone = () => {
  selected.value = new Set()
  reload()
}
const startOpen = ref(false)
const startName = ref('')
const startInput = ref('{}')
const starting = ref(false)
async function startWorkflow() {
  let input: unknown
  try {
    input = JSON.parse(startInput.value || 'null')
  } catch {
    return void toast.error('Input is not valid JSON')
  }
  starting.value = true
  try {
    const w = await store.start({ name: startName.value.trim(), input })
    startOpen.value = false
    toast.success(`Started ${w.name}`)
    await open(w.id)
  } catch (e) {
    toastFailure('Could not start the workflow', e)
  } finally {
    starting.value = false
  }
}
</script>

<template>
  <PageHeader title="Workflows" description="Durable runs with their full history.">
    <Button v-if="supports('workflows')" :disabled="!canOperate" :title="operatorTitle" @click="startOpen = true"><Plus /> Start workflow</Button>
  </PageHeader>

  <UnsupportedState v-if="!supports('workflows')" feature="the workflow engine" />
  <template v-else>
    <div class="flex flex-wrap gap-2" role="group" aria-label="Status summary of the loaded workflows">
      <button v-for="s in (['running', 'completed', 'failed'] as const)" :key="s" type="button" class="flex items-center gap-2 rounded-lg border px-3 py-1.5 text-sm outline-none transition-colors hover:bg-accent focus-visible:ring-2 focus-visible:ring-ring" :class="store.filters.status === s && 'bg-accent'" :aria-pressed="store.filters.status === s" @click="setStatus(store.filters.status === s ? '' : s)">
        <StatusBadge :status="s" /><span class="font-mono tabular-nums">{{ store.counts[s] ?? 0 }}</span>
      </button>
      <span class="self-center text-xs text-muted-foreground">of {{ store.items.length }} loaded</span>
    </div>
    <div class="flex flex-wrap items-center gap-2">
      <div class="relative">
        <Search class="pointer-events-none absolute left-2.5 top-2.5 size-4 text-muted-foreground" aria-hidden="true" />
        <Input v-model="search" class="w-64 pl-8" placeholder="Search by id or name" aria-label="Search workflows by id or name" />
      </div>
      <Select :model-value="store.filters.status || 'all'" @update:model-value="(v) => setStatus(v === 'all' ? '' : (v as WorkflowStatus))">
        <SelectTrigger class="w-40" aria-label="Filter by status"><SelectValue /></SelectTrigger>
        <SelectContent>
          <SelectItem value="all">All statuses</SelectItem>
          <SelectItem v-for="s in STATUSES" :key="s" :value="s">{{ s.replace('_', ' ') }}</SelectItem>
        </SelectContent>
      </Select>
    </div>

    <p v-if="store.error" class="rounded-lg border border-danger/40 bg-danger/10 px-4 py-3 text-sm text-danger" role="alert">{{ store.error }}</p>

    <WorkflowBulkActions :ids="[...selected]" @done="bulkDone" @clear="selected = new Set()" />

    <Card class="py-0">
      <Table>
        <TableHeader>
          <TableRow class="hover:bg-transparent">
            <TableHead class="w-10"><Checkbox :model-value="allSelected" :disabled="!canOperate" :title="operatorTitle" aria-label="Select all loaded workflows" @update:model-value="(v) => selectAll(v === true)" /></TableHead>
            <TableHead>Status</TableHead><TableHead>Workflow</TableHead><TableHead>Id</TableHead>
            <TableHead>Progress</TableHead><TableHead>Started</TableHead><TableHead class="text-right">Duration</TableHead>
          </TableRow>
        </TableHeader>
        <TableBody>
          <template v-if="!store.listLoaded">
            <TableRow v-for="i in 6" :key="i"><TableCell v-for="j in 7" :key="j"><Skeleton class="h-5 w-full" /></TableCell></TableRow>
          </template>
          <TableRow v-for="w in store.items" v-else :key="w.id" class="cursor-pointer" @click="open(w.id)">
            <TableCell @click.stop><Checkbox :model-value="selected.has(w.id)" :disabled="!canOperate" :title="operatorTitle" :aria-label="`Select ${w.id}`" @update:model-value="toggle(w.id)" /></TableCell>
            <TableCell><StatusBadge :status="w.status" /></TableCell>
            <TableCell class="font-medium">
              <NuxtLink :to="`/workflows/${encodeURIComponent(w.id)}`" class="hover:underline" @click.stop>{{ w.name }}</NuxtLink>
            </TableCell>
            <TableCell class="font-mono text-xs text-muted-foreground" :title="w.id">{{ shortId(w.id, 14) }}</TableCell>
            <TableCell class="min-w-32"><Progress :model-value="(w.steps_done / Math.max(w.steps_total, 1)) * 100" :aria-label="`${w.steps_done} of ${w.steps_total} steps`" /></TableCell>
            <TableCell class="text-muted-foreground">{{ formatRelative(w.started_at, now) }}</TableCell>
            <TableCell class="text-right font-mono text-xs tabular-nums">{{ duration(w) }}</TableCell>
          </TableRow>
        </TableBody>
      </Table>
      <EmptyState v-if="store.listLoaded && store.items.length === 0" class="m-4" :icon="GitBranch" title="No workflows match" description="Change the filters, or start one." />
    </Card>

    <div v-if="store.cursor" class="flex justify-center">
      <Button variant="outline" :disabled="store.listLoading" @click="store.loadList(false)">Load more</Button>
    </div>
  </template>

  <Dialog v-model:open="startOpen">
    <DialogContent>
      <DialogHeader><DialogTitle>Start a workflow</DialogTitle><DialogDescription>It runs on the registered definition with this name.</DialogDescription></DialogHeader>
      <form class="grid gap-4" @submit.prevent="startWorkflow">
        <div class="grid gap-1.5"><Label for="wf-name">Name</Label><Input id="wf-name" v-model="startName" placeholder="order" required /></div>
        <div class="grid gap-1.5"><Label for="wf-input">Input (JSON)</Label><Textarea id="wf-input" v-model="startInput" class="font-mono text-xs" rows="5" /></div>
        <DialogFooter><Button type="submit" :disabled="starting || !startName.trim()">Start</Button></DialogFooter>
      </form>
    </DialogContent>
  </Dialog>
</template>
