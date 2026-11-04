<script setup lang="ts">
import { Filter, GitBranch, Plus, Search, X } from 'lucide-vue-next'
import { toast } from 'vue-sonner'
import type { WorkflowDefinitionName, WorkflowStatus } from '~/types/workflow'
import { formatDuration, formatRelative, shortId } from '~/utils/format'
import { toggleSelected } from '~/utils/bulkWorkflows'
import { MAX_BULK_IDS } from '~/types/workflow'
import { conditionsToUrl, countConditions, describeCondition, matchedNotice, parseConditions, toAttributeQuery, validateCondition } from '~/utils/searchFilters'
import type { AttributeCondition } from '~/types/workflowFeatures'
import { toAttributeValue, validateValue } from '~/utils/attributes'
import { BUILD_FILTER_CONFLICT, buildFilterNotice, formatByteSize } from '~/utils/workflowOps'

useHead({ title: 'Workflows · JoobQ Console' })

const store = useWorkflowStore()
const workers = useWorkerStore()
const ns = useNamespaceFilter()
const { supports } = useCapabilities()
const router = useRouter()
const now = useClock()
const visibleRuns = computed(() => store.items.filter((w) => ns.matchesWorkflow(w)))

const STATUSES: WorkflowStatus[] = ['running', 'completed', 'failed', 'terminated', 'cancelled', 'timed_out', 'continued_as_new']
const route = useRoute()
const search = ref(store.filters.search)
const statusFromUrl = () => (STATUSES.includes(String(route.query.status) as WorkflowStatus) ? (String(route.query.status) as WorkflowStatus) : '')
store.filters.status = statusFromUrl()
const reload = () => void store.loadList(true)
// The URL is the source of truth for the status filter: the palette navigates to it, and the chips write to it.
watch(() => route.query.status, () => { if (statusFromUrl() !== store.filters.status) { store.filters.status = statusFromUrl(); reload() } })
const setStatus = (status: '' | WorkflowStatus) => router.replace({ query: { ...route.query, status: status || undefined } })

// ---- build filter: ?build= is a build id or a set id; the server refuses it together with attribute filters ----------------
const buildsOn = computed(() => supports('workflow_build_ids'))
const buildStore = useWorkflowBuildStore()
const buildFromUrl = () => (typeof route.query.build === 'string' ? route.query.build : '')
store.filters.build = buildFromUrl()
const setBuild = (build: string) => router.replace({ query: { ...route.query, build: build || undefined } })
watch(() => route.query.build, () => { if (buildFromUrl() !== store.filters.build) { store.filters.build = buildFromUrl(); reload() } })
// Build ids first (newest of each set first); a set id is listed only when it is not also a build id, since a single-build set often names itself after its build.
const buildOptions = computed(() => {
  const options = buildStore.builds.map((b) => ({ value: b.id, label: `build ${b.id}` }))
  for (const set of buildStore.sets) if (!options.some((o) => o.value === set.set)) options.push({ value: set.set, label: `set ${set.set}` })
  return options
})

// ---- tabs, kept in the URL: the registered workflows first, then the runs -----------------------------------------------
const TABS = ['registered', 'runs'] as const
type Tab = (typeof TABS)[number]
/** A status, build or attribute condition in the link means the runs were asked for (the palette's status shortcuts, shared searches). */
const wantsRuns = (q: Record<string, unknown>) => ['status', 'build', 'eq', 'prefix', 'range'].some((key) => q[key] !== undefined)
const tabFromUrl = (): Tab => TABS.find((t) => t === route.query.tab) ?? (wantsRuns(route.query) ? 'runs' : 'registered')
const tab = ref<Tab>(tabFromUrl())
// "registered" alone is the default, so it needs no mark in the link; every other case writes the tab down.
watch(tab, (t) => void router.replace({ query: { ...route.query, tab: t === 'registered' && !wantsRuns(route.query) ? undefined : t } }))
// Back and forward, or a link, changed the tab; and filters that arrive by a link or the palette ask for the runs. Filters that go away
// (the last chip removed) must not switch the tab, so that case is not a reason to look at the URL again.
watch(() => route.query.tab, () => {
  const next = tabFromUrl()
  if (next !== tab.value) tab.value = next
})
watch(() => wantsRuns(route.query), (wants) => {
  if (wants && route.query.tab === undefined) tab.value = 'runs'
})

// ---- search attributes: the conditions live in the URL as eq=name:value, prefix=name:value and range=name:from..to -----------
const attrs = useWorkflowAttributeStore()
const attributesOn = computed(() => supports('search_attributes'))
// Open from the first render when the link carries conditions (not after the catalog loads: a click on the toggle in between would close it).
const showFilters = ref(parseConditions(route.query as never).length > 0)
const urlKey = (q: Record<string, unknown>) => JSON.stringify(parseConditions(q as never).map(describeCondition))
const sendable = computed(() => toAttributeQuery(store.filters.conditions, attrs.items))
const active = computed(() => countConditions(sendable.value))
/** Conditions that cannot be sent (an unknown or hidden name, a value that does not fit, a catalog that did not load). */
const invalid = computed(() => store.filters.conditions.map((c) => ({ c, why: validateCondition(c, attrs.byName(c.name)) })).filter((x) => x.why !== null))
const isInvalid = (c: AttributeCondition) => invalid.value.find((x) => x.c === c)?.why ?? null
const parseUrl = () => parseConditions(route.query as never, attrs.limits.max_conditions)
const buildConflict = computed(() => !!store.filters.build && active.value > 0)
const notice = computed(() => matchedNotice(store.matched ?? undefined, store.truncated, attrs.limits.max_scan))
function applyConditions(conditions: AttributeCondition[]) {
  store.filters.conditions = conditions
  void router.replace({ query: { ...route.query, ...conditionsToUrl(toAttributeQuery(conditions, attrs.items)) } })
  reload()
}
const removeCondition = (i: number) => applyConditions(store.filters.conditions.filter((_, j) => j !== i))
watch(() => [route.query.eq, route.query.prefix, route.query.range], () => {
  // Back/forward or a pasted link: read the conditions again unless they are the ones already applied.
  if (urlKey(route.query) !== urlKey(conditionsToUrl(sendable.value))) {
    store.filters.conditions = parseUrl()
    reload()
  }
})
onMounted(async () => {
  void workers.load()
  if (buildsOn.value) void buildStore.load(true)
  if (attributesOn.value) {
    await attrs.load(true) // names may have been registered since the last visit
    void attrs.loadRetention()
    store.filters.conditions = parseUrl()
  } else store.filters.conditions = []
  reload()
  void store.loadDefinitions() // the tab's count shows whichever tab is open; after the above, which a request in front would delay
})
watchDebounced(search, (v) => { store.filters.search = v; reload() }, { debounce: 300 })
// Capabilities can arrive after the page: a server that turns out not to search by attribute must not be sent the conditions.
watch(attributesOn, (on) => {
  if (!on && store.filters.conditions.length) {
    store.filters.conditions = []
    reload()
  }
})
// Burst-safe: reload at most every 2 s, and keep the user's place ("load more") out of it by only refreshing the first page.
// An attribute search costs the engine up to a few thousand reads (and is rate limited), so with one active the page only says there is more.
const newResults = ref(false)
watchThrottled(() => store.listStale, (stale) => {
  if (!stale) return
  if (active.value > 0) newResults.value = true
  else reload()
}, { throttle: 2000, trailing: true })
watch(() => store.listLoading, (loading) => loading && (newResults.value = false))

const duration = (w: { started_at: number; closed_at: number | null }) => formatDuration((w.closed_at ?? now.value) - w.started_at)
const open = (id: string) => router.push(`/workflows/${encodeURIComponent(id)}`)

const { canOperate, operatorTitle } = useRole()
// Bulk selection: ids of the loaded runs, at most what one call takes. Dropped when the filters change the list.
const selected = ref<Set<string>>(new Set())
const toggle = (id: string) => (selected.value = toggleSelected(selected.value, id))
const pageIds = computed(() => visibleRuns.value.slice(0, MAX_BULK_IDS).map((w) => w.id))
const allSelected = computed(() => pageIds.value.length > 0 && pageIds.value.every((id) => selected.value.has(id)))
const selectAll = (on: boolean) => (selected.value = on ? new Set(pageIds.value) : new Set())
watch(() => [store.filters.status, store.filters.search, store.filters.build], () => (selected.value = new Set()))
const bulkDone = () => {
  selected.value = new Set()
  reload()
}
const startOpen = ref(false)
const startName = ref('')
const startInput = ref('{}')
const starting = ref(false)
const startAttrs = ref<{ name: string; value: string }[]>([])
const DEFAULT_BUILD = '__default'
const startBuild = ref(DEFAULT_BUILD)
const startTried = ref(false)
const startAttrType = (name: string) => attrs.byName(name)?.type ?? 'keyword'
const startAttrError = (a: { name: string; value: string }) => validateValue(startAttrType(a.name), a.value, attrs.limits.max_keyword_bytes)
const addStartAttr = () => {
  const d = attrs.writable.find((w) => !w.masked && !startAttrs.value.some((a) => a.name === w.name))
  if (d) startAttrs.value.push({ name: d.name, value: d.type === 'bool' ? 'true' : '' })
}
watch(startOpen, (o) => {
  if (!o) return
  startAttrs.value = []
  startTried.value = false
  startBuild.value = DEFAULT_BUILD
  if (buildsOn.value) void buildStore.load(true)
})
// The dialog suggests a few registered names that match what is typed (the whole list can be thousands: the Registered tab has it).
const suggestions = ref<WorkflowDefinitionName[]>([])
const suggestionsTotal = ref(0)
const suggestionsLoaded = ref(false)
let pickedFromChip = false
const pick = (name: string) => {
  if (startName.value === name) return
  pickedFromChip = true // choosing a name should not narrow the chips to that one name
  startName.value = name
}
watchDebounced([startOpen, startName], async ([open, name]) => {
  if (!open) return void ((suggestions.value = []), (suggestionsTotal.value = 0), (suggestionsLoaded.value = false)) // no stale chips when it opens again
  if (pickedFromChip) return void (pickedFromChip = false)
  const page = await store.suggestDefinitions(name, 8)
  if (!page) return
  suggestions.value = page.items
  suggestionsTotal.value = page.total
  suggestionsLoaded.value = true
}, { debounce: 150 })
const startFrom = (name: string) => {
  startName.value = name
  startOpen.value = true
}
async function startWorkflow() {
  let input: unknown
  try {
    input = JSON.parse(startInput.value || 'null')
  } catch {
    return void toast.error('Input is not valid JSON')
  }
  startTried.value = true
  if (startAttrs.value.some((a) => startAttrError(a))) return void toast.error('Fix the search attributes first')
  starting.value = true
  try {
    const search_attributes = Object.fromEntries(startAttrs.value.map((a) => [a.name, toAttributeValue(startAttrType(a.name), a.value)]))
    const w = await store.start({ name: startName.value.trim(), input, ...(startAttrs.value.length ? { search_attributes } : {}), ...(buildsOn.value && startBuild.value !== DEFAULT_BUILD ? { build: startBuild.value } : {}) })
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
    <Tabs v-model="tab">
      <div class="overflow-x-auto">
        <TabsList aria-label="Workflow views">
          <TabsTrigger value="registered">Registered<Badge v-if="store.definitionsLoaded" variant="muted" class="ml-1.5" data-testid="registered-count">{{ store.definitionsOverall.toLocaleString('en-US') }}</Badge></TabsTrigger>
          <TabsTrigger value="runs">Runs</TabsTrigger>
        </TabsList>
      </div>
      <TabsContent value="registered" class="mt-4">
        <RegisteredWorkflows @start="startFrom" />
      </TabsContent>
      <TabsContent value="runs" class="mt-4 space-y-6">
        <div class="flex flex-wrap gap-2" role="group" aria-label="Status summary of the loaded workflows">
          <button v-for="s in (['running', 'completed', 'failed'] as const)" :key="s" type="button" class="flex items-center gap-2 rounded-lg border px-3 py-1.5 text-sm outline-none transition-colors hover:bg-accent focus-visible:ring-2 focus-visible:ring-ring" :class="store.filters.status === s && 'bg-accent'" :aria-pressed="store.filters.status === s" @click="setStatus(store.filters.status === s ? '' : s)">
            <StatusBadge :status="s" /><span class="font-mono tabular-nums">{{ store.counts[s] ?? 0 }}</span>
          </button>
          <span class="self-center text-xs text-muted-foreground">of {{ store.items.length }} loaded</span>
        </div>
        <div class="flex flex-wrap items-center gap-2">
          <div class="relative">
            <Search class="pointer-events-none absolute left-2.5 top-2.5 size-4 text-muted-foreground" aria-hidden="true" />
            <Input v-model="search" class="w-64 pl-8" placeholder="Search by id or name" aria-label="Search workflows by id or name" :disabled="active > 0" :title="active > 0 ? 'A text search cannot be combined with attribute filters' : undefined" />
          </div>
          <Select :model-value="store.filters.status || 'all'" @update:model-value="(v) => setStatus(v === 'all' ? '' : (v as WorkflowStatus))">
            <SelectTrigger class="w-40" aria-label="Filter by status"><SelectValue /></SelectTrigger>
            <SelectContent>
              <SelectItem value="all">All statuses</SelectItem>
              <SelectItem v-for="s in STATUSES" :key="s" :value="s">{{ s.replace(/_/g, ' ') }}</SelectItem>
            </SelectContent>
          </Select>
          <Select v-if="buildsOn" :model-value="store.filters.build || 'all'" :disabled="active > 0" @update:model-value="(v) => setBuild(v === 'all' ? '' : String(v))">
            <SelectTrigger class="w-48" aria-label="Filter by build" :title="active > 0 ? BUILD_FILTER_CONFLICT : undefined" data-testid="build-filter"><SelectValue /></SelectTrigger>
            <SelectContent>
              <SelectItem value="all">Any build</SelectItem>
              <SelectItem v-for="o in buildOptions" :key="o.value" :value="o.value">{{ o.label }}</SelectItem>
              <SelectItem v-if="store.filters.build && !buildOptions.some((o) => o.value === store.filters.build)" :value="store.filters.build">{{ store.filters.build }}</SelectItem>
            </SelectContent>
          </Select>
          <Button v-if="attributesOn" variant="outline" :disabled="!!store.filters.build" :title="store.filters.build ? BUILD_FILTER_CONFLICT : undefined" :aria-expanded="showFilters" aria-controls="attribute-filter-panel" @click="showFilters = !showFilters"><Filter /> Attributes<Badge v-if="active > 0" variant="default" class="ml-1">{{ active }}</Badge></Button>
        </div>
        <div v-if="attributesOn && showFilters" id="attribute-filter-panel">
          <p v-if="attrs.error" class="rounded-lg border border-danger/40 bg-danger/10 px-4 py-3 text-sm text-danger" role="alert">{{ attrs.error }}</p>
          <AttributeFilterBuilder v-else :catalog="attrs.searchable" :applied="store.filters.conditions" :max-conditions="attrs.limits.max_conditions" @apply="applyConditions" />
        </div>
        <ul v-if="attributesOn && store.filters.conditions.length" class="flex flex-wrap items-center gap-2" aria-label="Applied attribute filters" data-testid="applied-filters">
          <li v-for="(c, i) in store.filters.conditions" :key="describeCondition(c) + i" class="inline-flex items-center gap-1 rounded-full border py-0.5 pl-2.5 pr-1 text-xs" :class="isInvalid(c) ? 'border-danger/50 bg-danger/10 text-danger' : 'bg-muted/40'" :data-invalid="isInvalid(c) ? 'true' : undefined">
            {{ describeCondition(c) }}<span v-if="isInvalid(c)" class="sr-only"> (not applied: {{ isInvalid(c) }})</span>
            <Button variant="ghost" size="icon-sm" class="size-5" :aria-label="`Remove filter ${describeCondition(c)}`" @click="removeCondition(i)"><X class="size-3" /></Button>
          </li>
        </ul>
     <p v-if="invalid.length" class="rounded-lg border border-danger/40 bg-danger/10 px-4 py-3 text-sm text-danger" role="alert" data-testid="invalid-conditions">
          {{ invalid.length === 1 ? 'One condition cannot be applied' : `${invalid.length} conditions cannot be applied` }} and the list below is not filtered by {{ invalid.length === 1 ? 'it' : 'them' }}:
          {{ invalid.map((x) => `${describeCondition(x.c)} (${x.why})`).join('; ') }}. Bulk actions are off until they are fixed or removed.
        </p>
        <p v-if="buildsOn && store.filters.build" class="text-sm" :class="buildConflict ? 'text-danger' : 'text-muted-foreground'" :role="buildConflict ? 'alert' : 'status'" data-testid="build-notice">
          <template v-if="buildConflict">{{ BUILD_FILTER_CONFLICT }} The attribute filters are applied and the build filter is ignored.</template><template v-else>{{ buildFilterNotice(store.filters.build) }}</template>
        </p>
        <p v-if="newResults" class="flex items-center gap-2 text-sm text-muted-foreground" role="status">
          Runs changed since this search. <Button variant="outline" size="sm" @click="reload">Search again</Button>
        </p>
        <p v-if="notice && !store.error" class="text-sm" :class="store.truncated ? 'text-warning' : 'text-muted-foreground'" role="status" aria-live="polite" data-testid="matched-notice">{{ notice }}</p>

        <p v-if="store.error" class="rounded-lg border border-danger/40 bg-danger/10 px-4 py-3 text-sm text-danger" role="alert">{{ store.error }}</p>

        <BulkActions v-if="invalid.length === 0" :ids="[...selected]" @done="bulkDone" @clear="selected = new Set()" />

        <Card class="py-0">
          <Table>
            <TableHeader>
              <TableRow class="hover:bg-transparent">
                <TableHead class="w-10"><Checkbox :model-value="allSelected" :disabled="!canOperate || invalid.length > 0" :title="operatorTitle" aria-label="Select all loaded workflows" @update:model-value="(v) => selectAll(v === true)" /></TableHead>
                <TableHead>Status</TableHead><TableHead>Workflow</TableHead><TableHead>Id</TableHead>
                <TableHead v-if="attributesOn" class="hidden lg:table-cell">Attributes</TableHead>
                <TableHead>Progress</TableHead><TableHead>Started</TableHead><TableHead class="text-right">Duration</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              <template v-if="!store.listLoaded">
                <TableRow v-for="i in 6" :key="i"><TableCell v-for="j in (attributesOn ? 8 : 7)" :key="j"><Skeleton class="h-5 w-full" /></TableCell></TableRow>
              </template>
              <TableRow v-for="w in visibleRuns" v-else :key="w.id" class="cursor-pointer" @click="open(w.id)">
                <TableCell @click.stop><Checkbox :model-value="selected.has(w.id)" :disabled="!canOperate || invalid.length > 0" :title="operatorTitle" :aria-label="`Select ${w.id}`" @update:model-value="toggle(w.id)" /></TableCell>
                <TableCell><StatusBadge :status="w.status" /></TableCell>
                <TableCell class="font-medium">
                  <NuxtLink :to="`/workflows/${encodeURIComponent(w.id)}`" class="hover:underline" @click.stop>{{ w.name }}</NuxtLink>
                  <Badge v-if="(w.run ?? 1) > 1" variant="muted" class="ml-2" :title="`Run ${w.run} of a continue-as-new chain`">run {{ w.run }}</Badge>
                  <Badge v-if="w.schedule" variant="muted" class="ml-2" :title="`Started by schedule ${w.schedule.schedule_id}`">scheduled</Badge>
                  <Badge v-if="buildsOn && w.build" variant="muted" class="ml-2" :title="`Pinned to build ${w.build.id} (set ${w.build.set})`" :data-testid="`build-${w.id}`">build {{ w.build.id }}</Badge>
                </TableCell>
                <TableCell class="font-mono text-xs text-muted-foreground" :title="w.id">{{ shortId(w.id, 14) }}</TableCell>
                <TableCell v-if="attributesOn" class="hidden max-w-80 lg:table-cell"><AttributeChips :attributes="w.attributes" /></TableCell>
                <TableCell class="min-w-32"><Progress :model-value="(w.steps_done / Math.max(w.steps_total, 1)) * 100" :aria-label="`${w.steps_done} of ${w.steps_total} steps`" /></TableCell>
                <TableCell class="text-muted-foreground">{{ formatRelative(w.started_at, now) }}</TableCell>
                <TableCell class="text-right font-mono text-xs tabular-nums">{{ duration(w) }}</TableCell>
              </TableRow>
            </TableBody>
          </Table>
          <EmptyState v-if="store.listLoaded && visibleRuns.length === 0" class="m-4" :icon="GitBranch" title="No workflows match" :description="active > 0 ? 'No run has all of these attributes. Loosen a condition or clear the filters.' : 'Change the filters, or start one.'" />
        </Card>

        <div v-if="store.cursor" class="flex justify-center">
          <Button variant="outline" :disabled="store.listLoading" @click="store.loadList(false)">Load more</Button>
        </div>
        <p v-if="supports('workflow_retention') && attrs.retention?.enabled" class="text-xs text-muted-foreground" data-testid="retention-note">
          Finished runs are deleted {{ attrs.retention.days }} days after they close, oldest first; open runs are never deleted.
          <template v-if="attrs.retention.last_run">The last pass removed {{ attrs.retention.last_run.removed }} ({{ attrs.retention.total_removed }} in all).</template>
          <template v-if="attrs.retention.archive">
            Each run is exported to the <NuxtLink to="/workflow-archive" class="underline underline-offset-2">archive</NuxtLink> first{{ attrs.retention.archive.redacted ? ', without its payloads (those copies cannot be replayed)' : '' }}: {{ attrs.retention.archive.archived_total }} archived{{ attrs.retention.archive.runs !== null ? `, ${attrs.retention.archive.runs} files now (${attrs.retention.archive.max_runs} at most, ${attrs.retention.archive.max_bytes === null ? '?' : formatByteSize(attrs.retention.archive.max_bytes)} each)` : '' }}.
            <span v-if="attrs.retention.archive.failures > 0" class="text-warning" data-testid="archive-failures">{{ attrs.retention.archive.failures }} {{ attrs.retention.archive.failures === 1 ? 'run was' : 'runs were' }} left in place because archiving failed.</span>
          </template>
        </p>
      </TabsContent>
    </Tabs>
  </template>

  <Dialog v-model:open="startOpen">
    <DialogContent>
      <DialogHeader><DialogTitle>Start a workflow</DialogTitle><DialogDescription>It runs on the registered definition with this name.</DialogDescription></DialogHeader>
      <form class="grid gap-4" @submit.prevent="startWorkflow">
        <div class="grid gap-1.5">
          <Label for="wf-name">Name</Label>
          <Input id="wf-name" v-model="startName" placeholder="order" required />
          <div v-if="suggestions.length" class="flex flex-wrap items-center gap-1.5" role="group" aria-label="Registered workflows that match">
            <Button
              v-for="d in suggestions"
              :key="d.name"
              type="button"
              size="sm"
              :variant="startName.trim() === d.name ? 'default' : 'outline'"
              :aria-pressed="startName.trim() === d.name"
              @click="pick(d.name)"
            >{{ d.name }}</Button>
          </div>
          <p v-if="suggestionsTotal > suggestions.length" class="text-xs text-muted-foreground" aria-live="polite" data-testid="suggestions-more">{{ (suggestionsTotal - suggestions.length).toLocaleString('en-US') }} more match: keep typing to narrow the list.</p>
          <p v-else-if="suggestionsLoaded && !suggestions.length && startName.trim()" class="text-xs text-muted-foreground" aria-live="polite">No registered workflow matches. A worker has to register a workflow before it can be started.</p>
        </div>
        <div class="grid gap-1.5"><Label for="wf-input">Input (JSON)</Label><Textarea id="wf-input" v-model="startInput" class="font-mono text-xs" rows="5" /></div>
        <div v-if="buildsOn" class="grid gap-1.5">
          <Label for="wf-build">Build (optional)</Label>
          <Select v-model="startBuild">
            <SelectTrigger id="wf-build" data-testid="start-build"><SelectValue /></SelectTrigger>
            <SelectContent>
              <SelectItem :value="DEFAULT_BUILD">The workflow's default build</SelectItem>
              <SelectItem v-for="b in buildStore.builds" :key="b.id" :value="b.id">{{ b.id }} (set {{ b.set }})</SelectItem>
            </SelectContent>
          </Select>
          <p class="text-xs text-muted-foreground">Pins this run to the build's set: only workers of that set run it. A run with no worker alive in its set waits.</p>
        </div>
        <fieldset v-if="attributesOn" class="grid gap-2">
          <legend class="text-sm font-medium">Search attributes (optional)</legend>
          <div v-for="(a, i) in startAttrs" :key="i" class="grid grid-cols-[9rem_minmax(0,1fr)_auto] items-start gap-2">
            <Select :model-value="a.name" @update:model-value="(v) => { a.name = String(v); a.value = startAttrType(a.name) === 'bool' ? 'true' : '' }">
              <SelectTrigger :aria-label="`Attribute ${i + 1}`"><SelectValue /></SelectTrigger>
              <SelectContent><SelectItem v-for="d in attrs.writable.filter((w) => w.name === a.name || !startAttrs.some((x) => x.name === w.name))" :key="d.name" :value="d.name">{{ d.name }} ({{ d.type }})</SelectItem></SelectContent>
            </Select>
            <div>
              <Select v-if="startAttrType(a.name) === 'bool'" v-model="a.value">
                <SelectTrigger :aria-label="`Value of ${a.name}`"><SelectValue /></SelectTrigger>
                <SelectContent><SelectItem value="true">true</SelectItem><SelectItem value="false">false</SelectItem></SelectContent>
              </Select>
              <Input v-else v-model="a.value" :aria-label="`Value of ${a.name}`" :aria-invalid="(startTried || a.value !== '') && !!startAttrError(a)" />
              <p v-if="(startTried || a.value !== '') && startAttrError(a)" class="mt-1 text-xs text-danger" role="alert">{{ startAttrError(a) }}</p>
            </div>
            <Button type="button" variant="ghost" size="icon-sm" :aria-label="`Remove ${a.name}`" @click="startAttrs.splice(i, 1)"><X /></Button>
          </div>
          <div><Button type="button" variant="outline" size="sm" :disabled="startAttrs.length >= attrs.writable.length" @click="addStartAttr"><Plus /> Add attribute</Button></div>
        </fieldset>
        <DialogFooter><Button type="submit" :disabled="starting || !startName.trim()">Start</Button></DialogFooter>
      </form>
    </DialogContent>
  </Dialog>
</template>
