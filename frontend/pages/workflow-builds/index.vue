<script setup lang="ts">
import { Boxes, CheckCircle2, Pin, Rocket, Trash2, TriangleAlert } from 'lucide-vue-next'
import { toast } from 'vue-sonner'
import type { BuildSet } from '~/types/workflowFeatures'
import { toastFailure } from '~/utils/errors'
import {
  buildInUse, foldRepin, forceCannotOverride, inUseText, repinCanContinue, NEEDS_ADMIN, repinText, SET_HEALTH_TEXT, setHealth, validateLimit, type InUse, type RepinProgress,
} from '~/utils/workflowOps'

useHead({ title: 'Worker builds · JoobQ Console' })
const store = useWorkflowBuildStore()
const ns = useNamespaceFilter()
const { supports } = useCapabilities()
const { isAdmin } = useRole()
const adminTitle = computed(() => (isAdmin.value ? undefined : NEEDS_ADMIN))

onMounted(() => supports('workflow_build_ids') && void store.load())
// Workers report every 3 s and count as alive for 10 s, so the page asks again now and then.
// It stays quiet while the tab is hidden, while a dialog is open (the page under it is not being read) and for a minute after a 429.
const visibility = useDocumentVisibility()
useIntervalFn(() => {
  if (!supports('workflow_build_ids') || store.busy || visibility.value === 'hidden' || dialog.value || Date.now() < store.backoffUntil) return
  void store.load(true)
}, 15_000)

// ---- which workflow the "current" marker is for ----------------------------------------------------------------------
const workflowInput = ref(store.workflow)
const workflowProblem = computed(() => {
  const v = workflowInput.value.trim()
  return v === '' || v === '*' || WORKFLOW_NAME.test(v) ? null : 'A workflow name, or * for every workflow without a default'
})
watchDebounced(workflowInput, (v) => {
  if (workflowProblem.value) return
  store.workflow = v.trim() || '*'
  void store.load(true)
}, { debounce: 400 })

const visibleSets = computed(() => store.sets.filter((s) => ns.matchesBuildSet(s)))
const description = computed(() => `${visibleSets.value.length} compatibility ${visibleSets.value.length === 1 ? 'set' : 'sets'}${ns.isFiltered.value ? ` (filtered from ${store.sets.length})` : ''}. A run is pinned to a set when it starts and only that set's workers run it.`)
const health = (s: BuildSet) => setHealth(s, store.pinnedSets.has(s.set))
const HEALTH_TONE = { stalled: 'warning', ready: 'default', drained: 'success', active: 'active', idle: 'muted' } as const
const stalled = computed(() => visibleSets.value.filter((s) => s.stalled))

// ---- dialogs ----------------------------------------------------------------------------------------------------------------
type Kind = 'promote' | 'retire' | 'repin'
const dialog = ref<{ kind: Kind; set: BuildSet } | null>(null)
const close = () => (dialog.value = null)
const busy = computed(() => store.busy)
const pickBuild = ref('')
function open(kind: Kind, set: BuildSet) {
  dialog.value = { kind, set }
  // Retiring is for good: nothing is preselected. Promote and re-pin start from the newest build (or, for a set whose builds are all retired, the set id the server also accepts).
  pickBuild.value = kind === 'retire' ? '' : (newestFirst(set.builds)[0] ?? (kind === 'repin' ? set.set : ''))
  if (kind === 'promote') promoteTarget.value = store.workflow
  if (kind === 'retire') {
    inUse.value = null
    force.value = false
  }
  if (kind === 'repin') {
    repinTo.value = DEFAULT
    limit.value = 100
    progress.value = null
  }
}

// promote
const promoteTarget = ref('*')
const promoteProblem = computed(() => ((promoteTarget.value.trim() === '*' || WORKFLOW_NAME.test(promoteTarget.value.trim())) ? null : 'A workflow name, or * for every workflow without a default'))
async function promote() {
  if (promoteProblem.value || !pickBuild.value) return
  const target = promoteTarget.value.trim()
  try {
    const r = await store.promote(pickBuild.value, target)
    close()
    toast.success(`New runs of ${r.workflow === '*' ? 'every workflow without a default' : r.workflow} start on ${r.build}`, { description: `Set ${r.set}. Runs already open keep their pin.` })
  } catch (e) {
    toastFailure('Could not promote the build', e)
  }
}

// retire
const inUse = ref<InUse | null>(null)
const force = ref(false)
async function retire() {
  if (!pickBuild.value) return
  const build = pickBuild.value
  try {
    await store.retire(build, force.value)
    close()
    toast.success(`Retired ${build}`, { description: 'It cannot be registered or promoted again. Stop its workers.' })
  } catch (e) {
    const use = buildInUse(e)
    if (use) {
      inUse.value = use
      force.value = false
    } else toastFailure('Could not retire the build', e)
  }
}

// bulk re-pin: one batch per call, and the dialog keeps asking while runs remain
const DEFAULT = '__default'
const repinTo = ref(DEFAULT)
const limit = ref(100)
const progress = ref<RepinProgress | null>(null)
const limitProblem = computed(() => validateLimit(limit.value))
const targets = computed(() => store.builds.filter((b) => b.set !== dialog.value?.set.set))
// While a batch can be followed by another the target stays fixed; once it cannot (done, or nothing moved) the choices open again.
const locked = computed(() => !!progress.value && repinCanContinue(progress.value))
watch([pickBuild, repinTo, limit], () => {
  if (progress.value && !repinCanContinue(progress.value)) progress.value = null
})
async function repin() {
  const d = dialog.value
  if (!d || limitProblem.value || !pickBuild.value) return
  try {
    const result = await store.repin(pickBuild.value, { ...(repinTo.value !== DEFAULT ? { to: repinTo.value } : {}), limit: limit.value })
    progress.value = foldRepin(progress.value, result)
    if (result.moved === 0 && result.remaining > 0) toast.warning('No run could be moved', { description: 'A run whose workflow has no default build stays where it is: choose a target build or promote a default.' })
  } catch (e) {
    toastFailure('Could not re-pin the runs', e)
  }
}
</script>

<template>
  <PageHeader title="Worker builds" :description="supports('workflow_build_ids') ? description : undefined" />

  <EmptyState
    v-if="!supports('workflow_build_ids')"
    :icon="Boxes"
    title="Worker build ids are not available on this server"
    description="The connected backend does not report workflow_build_ids. It needs the joobq-pro workflow engine with build ids; upgrade joobqui and joobq-pro, or switch the console to mock mode."
  />
  <template v-else>
    <div class="flex flex-wrap items-end gap-3">
      <div class="grid gap-1.5">
        <Label for="builds-workflow">New runs of workflow</Label>
        <Input id="builds-workflow" v-model="workflowInput" class="w-64 font-mono text-xs" placeholder="* (every workflow)" autocomplete="off" :aria-invalid="!!workflowProblem" aria-describedby="builds-workflow-help" />
      </div>
      <p id="builds-workflow-help" class="pb-2 text-xs" :class="workflowProblem ? 'text-danger' : 'text-muted-foreground'" :role="workflowProblem ? 'alert' : undefined">
        {{ workflowProblem ?? 'Marks the set that workflow starts on. A workflow without a default of its own uses the * default.' }}
      </p>
    </div>

    <div v-if="stalled.length" class="flex items-start gap-3 rounded-lg border border-warning/40 bg-warning/10 px-4 py-3 text-sm" role="alert" data-testid="stalled-banner">
      <TriangleAlert class="mt-0.5 size-4 shrink-0 text-warning" aria-hidden="true" />
      <div>
        <p class="font-medium">{{ stalled.length === 1 ? 'A set has' : `${stalled.length} sets have` }} no live worker</p>
        <p class="text-muted-foreground">Runs pinned to {{ stalled.map((s) => s.set).join(', ') }} wait: no other build will run them. Start a worker of the build, or re-pin the runs.</p>
      </div>
    </div>

    <p v-if="store.error" class="rounded-lg border border-danger/40 bg-danger/10 px-4 py-3 text-sm text-danger" role="alert">{{ store.error }}</p>
    <Skeleton v-if="!store.loaded && !store.error" class="h-60" />
    <EmptyState v-else-if="store.loaded && visibleSets.length === 0" :icon="Boxes" :title="ns.isFiltered.value ? 'No build sets match the active filter' : 'No builds registered'" :description="ns.isFiltered.value ? 'Clear the team or worker filter to see all registered build sets.' : 'Workers name the code they carry with JOOBQ_PRO_BUILD_ID. A set appears here once a worker of it has registered.'" />
    <div v-else-if="store.loaded" class="rounded-lg border">
      <Table>
        <TableHeader>
          <TableRow>
            <TableHead>Set</TableHead>
            <TableHead>Starts new runs of</TableHead>
            <TableHead class="text-right">Open runs</TableHead>
            <TableHead class="text-right">Workers</TableHead>
            <TableHead class="text-right">Backlog</TableHead>
            <TableHead>State</TableHead>
            <TableHead class="text-right">Actions</TableHead>
          </TableRow>
        </TableHeader>
        <TableBody>
          <TableRow v-for="s in visibleSets" :key="s.set" :data-testid="`set-${s.set}`" :data-state-health="health(s)">
            <TableCell class="min-w-48 align-top">
              <div class="font-mono font-medium">{{ s.set }}</div>
              <ul class="mt-1 flex flex-wrap gap-1" :aria-label="`Builds of ${s.set}`">
                <li v-for="b in s.builds" :key="b"><Badge variant="muted" class="font-mono">{{ b }}</Badge></li>
                <li v-if="s.builds.length === 0" class="text-xs text-muted-foreground">all builds retired</li>
              </ul>
            </TableCell>
            <TableCell class="min-w-40 align-top text-sm">
              <ul v-if="s.default_for.length" class="flex flex-wrap gap-1" :aria-label="`Workflows that start on ${s.set}`">
                <li v-for="w in s.default_for" :key="w"><Badge variant="default" class="font-mono">{{ w === '*' ? '* (the rest)' : w }}</Badge></li>
              </ul>
              <span v-else class="text-muted-foreground">none</span>
              <Badge v-if="s.current" variant="active" class="mt-1" :data-testid="`current-${s.set}`">starts {{ store.workflow === '*' ? 'the rest' : store.workflow }}</Badge>
            </TableCell>
            <TableCell class="align-top text-right tabular-nums">
              <NuxtLink v-if="s.pinned > 0" :to="`/workflows?build=${encodeURIComponent(s.set)}`" class="underline-offset-2 hover:underline" :aria-label="`${s.pinned} open runs pinned to ${s.set}, show them`">{{ s.pinned }}</NuxtLink>
              <span v-else class="text-muted-foreground">0</span>
            </TableCell>
            <TableCell class="align-top text-right tabular-nums" :class="s.workers === 0 && 'text-warning'">{{ s.workers }}</TableCell>
            <TableCell class="align-top text-right tabular-nums" :class="s.backlog > 0 && 'text-warning'">{{ s.backlog }}</TableCell>
            <TableCell class="min-w-56 max-w-80 align-top text-sm">
              <Badge :variant="HEALTH_TONE[health(s)]" :data-testid="`health-${s.set}`">{{ SET_HEALTH_TEXT[health(s)].label }}</Badge>
              <p class="mt-1 text-xs text-muted-foreground">{{ SET_HEALTH_TEXT[health(s)].help(s) }}</p>
            </TableCell>
            <TableCell class="min-w-40 align-top">
              <div class="flex flex-wrap justify-end gap-1.5">
                <Button size="sm" variant="outline" :disabled="!isAdmin || s.builds.length === 0 || busy" :title="adminTitle ?? 'Make new runs start on this set'" :aria-label="`Promote a build of ${s.set}`" @click="open('promote', s)"><Rocket /> <span class="hidden 2xl:inline">Promote</span></Button>
                <Button size="sm" variant="outline" :disabled="!isAdmin || s.pinned === 0 || busy" :title="adminTitle ?? (s.pinned === 0 ? 'No open run is pinned here' : 'Move the open runs pinned here')" :aria-label="`Re-pin the runs of ${s.set}`" @click="open('repin', s)"><Pin /> <span class="hidden 2xl:inline">Re-pin runs</span></Button>
                <Button size="sm" variant="ghost" :disabled="!isAdmin || s.builds.length === 0 || busy" :title="adminTitle ?? 'Retire a build for good'" :aria-label="`Retire a build of ${s.set}`" @click="open('retire', s)"><Trash2 /></Button>
              </div>
            </TableCell>
          </TableRow>
        </TableBody>
      </Table>
    </div>
    <p v-if="store.truncated" class="text-sm text-warning" role="status" data-testid="builds-truncated">Only the first 100 sets are listed. Retire the builds nobody runs any more to see the rest.</p>
    <p class="text-xs text-muted-foreground">
      Workers report every 3 s and count as alive for 10 s, so a hung worker that still reports counts as alive. Runs started before build ids were turned on are not pinned and are not counted here.
      This page never starts or stops workers: it only says where runs go.
    </p>
  </template>

  <!-- promote -->
  <Dialog :open="dialog?.kind === 'promote'" @update:open="(v) => !v && close()">
    <DialogContent class="max-h-[90vh] overflow-y-auto">
      <DialogHeader>
        <DialogTitle>Promote a build</DialogTitle>
        <DialogDescription>New runs of the workflow start on the set of this build. Runs that are already open keep their pin; use Re-pin to move them.</DialogDescription>
      </DialogHeader>
      <RollingDeployNote />
      <form class="grid gap-4" @submit.prevent="promote">
        <div class="grid gap-1.5">
          <Label for="promote-build">Build</Label>
          <Select v-model="pickBuild">
            <SelectTrigger id="promote-build" data-testid="promote-build"><SelectValue /></SelectTrigger>
            <SelectContent><SelectItem v-for="b in newestFirst(dialog?.set.builds ?? [])" :key="b" :value="b">{{ b }}</SelectItem></SelectContent>
          </Select>
        </div>
        <div class="grid gap-1.5">
          <Label for="promote-workflow">For workflow</Label>
          <Input id="promote-workflow" v-model="promoteTarget" class="font-mono text-xs" autocomplete="off" :aria-invalid="!!promoteProblem" aria-describedby="promote-workflow-help" data-testid="promote-workflow" />
          <p id="promote-workflow-help" class="text-xs" :class="promoteProblem ? 'text-danger' : 'text-muted-foreground'" :role="promoteProblem ? 'alert' : undefined">
            {{ promoteProblem ?? 'A registered workflow name, or * for every workflow that has no default of its own.' }}
          </p>
        </div>
        <DialogFooter><Button type="submit" :disabled="busy || !!promoteProblem || !pickBuild" data-testid="promote-submit">Promote</Button></DialogFooter>
      </form>
    </DialogContent>
  </Dialog>

  <!-- retire -->
  <Dialog :open="dialog?.kind === 'retire'" @update:open="(v) => !v && close()">
    <DialogContent class="max-h-[90vh] overflow-y-auto">
      <DialogHeader>
        <DialogTitle>Retire a build</DialogTitle>
        <DialogDescription>Retiring is for good: the build cannot be registered or promoted again. Stop its workers afterwards. This cannot be undone.</DialogDescription>
      </DialogHeader>
      <form class="grid gap-4" @submit.prevent="retire">
        <div class="grid gap-1.5">
          <Label for="retire-build">Build</Label>
          <Select v-model="pickBuild" @update:model-value="inUse = null">
            <SelectTrigger id="retire-build" data-testid="retire-build"><SelectValue placeholder="Choose the build to retire" /></SelectTrigger>
            <SelectContent><SelectItem v-for="b in newestFirst(dialog?.set.builds ?? [])" :key="b" :value="b">{{ b }}</SelectItem></SelectContent>
          </Select>
        </div>
        <div v-if="inUse" class="space-y-2 rounded-lg border border-danger/40 bg-danger/10 px-3 py-2 text-sm" role="alert" data-testid="in-use">
          <p class="font-medium text-danger">409 build_in_use</p>
          <p>{{ inUseText(pickBuild, inUse) }}</p>
          <ul class="list-inside list-disc text-muted-foreground">
            <li>Open runs pinned to its set: {{ inUse.pinned }}</li>
            <li>Default for: {{ inUse.workflow ?? 'no workflow' }}</li>
          </ul>
          <label v-if="!forceCannotOverride(inUse)" class="flex items-start gap-2"><Checkbox v-model="force" aria-label="Retire it anyway" data-testid="retire-force" /> <span>Retire it anyway (force).</span></label>
        </div>
        <DialogFooter>
          <Button type="submit" variant="destructive" :disabled="busy || !pickBuild || (!!inUse && (forceCannotOverride(inUse) || !force))" data-testid="retire-submit">{{ inUse ? 'Retire anyway' : 'Retire' }}</Button>
        </DialogFooter>
      </form>
    </DialogContent>
  </Dialog>

  <!-- bulk re-pin -->
  <Dialog :open="dialog?.kind === 'repin'" @update:open="(v) => !v && close()">
    <DialogContent class="max-h-[90vh] overflow-y-auto">
      <DialogHeader>
        <DialogTitle>Re-pin the runs of {{ dialog?.set.set }}</DialogTitle>
        <DialogDescription>Moves open runs pinned to this set onto another build, a batch at a time. You are saying that the target can carry their histories: the server does not check it, and a wrong choice makes runs fail or wait.</DialogDescription>
      </DialogHeader>
      <RollingDeployNote />
      <form class="grid gap-4" @submit.prevent="repin">
        <div class="grid gap-1.5">
          <Label for="repin-build">Runs pinned to</Label>
          <Select v-model="pickBuild" :disabled="locked">
            <SelectTrigger id="repin-build" data-testid="repin-build"><SelectValue /></SelectTrigger>
            <SelectContent>
              <SelectItem v-for="b in newestFirst(dialog?.set.builds ?? [])" :key="b" :value="b">{{ b }}</SelectItem>
              <SelectItem v-if="dialog && dialog.set.builds.length === 0" :value="dialog.set.set">{{ dialog.set.set }} (the set: all its builds are retired)</SelectItem>
            </SelectContent>
          </Select>
        </div>
        <div class="grid gap-1.5">
          <Label for="repin-to-build">Move them to</Label>
          <Select v-model="repinTo" :disabled="locked">
            <SelectTrigger id="repin-to-build" data-testid="repin-to"><SelectValue /></SelectTrigger>
            <SelectContent>
              <SelectItem :value="DEFAULT">Each run's workflow default</SelectItem>
              <SelectItem v-for="b in targets" :key="b.id" :value="b.id">{{ b.id }} (set {{ b.set }})</SelectItem>
            </SelectContent>
          </Select>
        </div>
        <div class="grid gap-1.5">
          <Label for="repin-limit">Runs per call (1 to 200)</Label>
          <Input id="repin-limit" v-model.number="limit" type="number" min="1" max="200" :aria-invalid="!!limitProblem" aria-describedby="repin-limit-help" />
          <p id="repin-limit-help" class="text-xs" :class="limitProblem ? 'text-danger' : 'text-muted-foreground'" :role="limitProblem ? 'alert' : undefined">{{ limitProblem ?? 'Only one bulk re-pin runs at a time on a server; ask again if it says it is busy.' }}</p>
        </div>
        <p v-if="progress" class="flex items-start gap-2 rounded-lg border px-3 py-2 text-sm" :class="progress.remaining === 0 ? 'border-success/40 bg-success/10' : 'bg-muted/40'" role="status" data-testid="repin-progress">
          <CheckCircle2 v-if="progress.remaining === 0" class="mt-0.5 size-4 shrink-0 text-success" aria-hidden="true" />
          <span>{{ repinText(progress) }}</span>
        </p>
        <DialogFooter>
          <Button v-if="progress && !repinCanContinue(progress)" type="button" variant="outline" @click="close">{{ progress.remaining === 0 ? 'Done' : 'Close' }}</Button>
          <Button v-else type="submit" :disabled="busy || !!limitProblem || !pickBuild" data-testid="repin-submit">{{ progress ? 'Continue' : 'Re-pin runs' }}</Button>
        </DialogFooter>
      </form>
    </DialogContent>
  </Dialog>
</template>
