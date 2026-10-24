<script setup lang="ts">
import { ArrowRightCircle, GitCompare, History, Send, Shuffle } from 'lucide-vue-next'
import { toast } from 'vue-sonner'
import { ApiError } from '~/types/api'
import type { MigrateResult, ReplayResult, UpdateOutcome } from '~/types/workflowFeatures'
import type { WorkflowDetail } from '~/types/workflow'
import { toastFailure } from '~/utils/errors'
import {
  CONTINUE_REFUSED, DEFAULT_UPDATE_WAIT_MS, isConflict, isPending, migrationDiverged, newUpdateId, pollDelay, validateUpdateId, validateUpdateWait,
} from '~/utils/workflowLifecycle'

/** Continue as new, replay, migrate and send an update: the lifecycle actions of an open run, each gated by its capability. */
const props = defineProps<{ workflow: WorkflowDetail; open: boolean }>()
const emit = defineEmits<{ changed: [] }>()

const store = useWorkflowStore()
const router = useRouter()
const { supports } = useCapabilities()
const { canOperate, isAdmin, operatorTitle } = useRole()

const dialog = ref<'continue' | 'replay' | 'migrate' | 'update' | null>(null)
const busy = ref(false)
const close = () => (dialog.value = null)

/** Why a control is off: the role, the server, or the state of the run. */
const why = (feature: Parameters<typeof supports>[0], label: string, needsOpen: boolean): string | undefined => {
  if (!supports(feature)) return `This server does not report ${label}`
  if (!canOperate.value) return operatorTitle.value
  if (needsOpen && !props.open) return 'Only an open run can do this'
  return undefined
}
const reasons = computed(() => ({
  continue: why('continue_as_new', 'continue-as-new', true),
  replay: why('workflow_replay', 'replay', false),
  migrate: why('workflow_versioning', 'workflow versioning', true),
  update: why('workflow_updates', 'workflow updates', true),
}))
const unsupported = computed(() => (['continue_as_new', 'workflow_replay', 'workflow_versioning', 'workflow_updates'] as const).filter((f) => !supports(f)))

// ---- continue as new -------------------------------------------------------------------------------------------------
const continueInput = ref('')
async function continueAsNew() {
  let input: unknown
  try {
    input = continueInput.value.trim() ? JSON.parse(continueInput.value) : undefined
  } catch {
    return void toast.error('Input is not valid JSON')
  }
  busy.value = true
  try {
    const next = await store.continueAsNew(props.workflow.id, input)
    close()
    continueInput.value = ''
    toast.success('Continued as new', { description: `Run ${next.run ?? ''} is ${next.id}` })
    await router.push(`/workflows/${encodeURIComponent(next.id)}`)
  } catch (e) {
    if (isConflict(e)) toast.error('Cannot continue as new', { description: CONTINUE_REFUSED })
    else toastFailure('Could not continue as new', e)
  } finally {
    busy.value = false
  }
}

// ---- replay ------------------------------------------------------------------------------------------------------------------
const replayResult = ref<ReplayResult | null>(null)
const replayError = ref<string | null>(null)
async function runReplay() {
  replayResult.value = null
  replayError.value = null
  busy.value = true
  try {
    replayResult.value = await store.replay(props.workflow.id)
  } catch (e) {
    replayError.value = e instanceof Error ? e.message : 'The replay could not run'
  } finally {
    busy.value = false
  }
}
function openReplay() {
  dialog.value = 'replay'
  void runReplay()
}

// ---- migrate: always a dry run first; a divergence is forced only by an admin, after confirming ----------------------------
const preview = ref<MigrateResult | null>(null)
const migrated = ref<MigrateResult | null>(null)
const migrateError = ref<string | null>(null)
const forceConfirmed = ref(false)
async function runDryRun() {
  preview.value = migrated.value = null
  migrateError.value = null
  forceConfirmed.value = false
  busy.value = true
  try {
    preview.value = await store.migrate(props.workflow.id, { dry_run: true })
  } catch (e) {
    migrateError.value = e instanceof Error ? e.message : 'The check could not run'
  } finally {
    busy.value = false
  }
}
function openMigrate() {
  dialog.value = 'migrate'
  void runDryRun()
}
const alreadyCurrent = computed(() => !!preview.value && preview.value.from === preview.value.to)
const diverged = computed(() => !!preview.value && !alreadyCurrent.value && !preview.value.replay.ok)
async function doMigrate(force: boolean) {
  busy.value = true
  try {
    const result = await store.migrate(props.workflow.id, force ? { force: true } : {})
    migrated.value = result
    if (result.migrated) {
      toast.success('Migrated', { description: `Now on definition ${result.to.slice(0, 12)}` })
      emit('changed')
    } else {
      preview.value = result // the engine checked again and still refuses (or the run moved on in between)
      toast.warning('Not migrated', { description: migrationDiverged(result) ? 'The new code would decide differently.' : 'Nothing to do.' })
    }
  } catch (e) {
    toastFailure('Could not migrate', e)
  } finally {
    busy.value = false
  }
}

// ---- send an update ----------------------------------------------------------------------------------------------------------
const updateName = ref('')
const updateInput = ref('{}')
const updateId = ref(newUpdateId())
const waitMs = ref(DEFAULT_UPDATE_WAIT_MS)
const outcome = ref<UpdateOutcome | null>(null)
const polling = ref(false)
let pollRun = 0
const idProblem = computed(() => validateUpdateId(updateId.value))
const waitProblem = computed(() => validateUpdateWait(waitMs.value))

/** What the current update id was used for: another name or input is another update, so it takes another id. */
let sentWith: { name: string; input: string } | null = null
watch([updateName, updateInput], ([name, input]) => {
  if (!sentWith || (sentWith.name === name.trim() && sentWith.input === input.trim())) return
  pollRun++
  polling.value = false
  outcome.value = null
  updateId.value = newUpdateId()
  sentWith = null
})

function resetUpdate() {
  sentWith = null
  pollRun++ // stops a poll in flight
  polling.value = false
  outcome.value = null
  updateId.value = newUpdateId()
}
function openUpdate() {
  resetUpdate()
  dialog.value = 'update'
}
const sleep = (ms: number) => new Promise<void>((resolve) => setTimeout(resolve, ms))

/** A 202 means the update is recorded and still running: ask for its outcome until it is known or the dialog is closed. */
async function poll(id: string, updateKey: string) {
  const mine = ++pollRun
  polling.value = true
  try {
    for (let attempt = 0; mine === pollRun; attempt++) {
      await sleep(pollDelay(attempt))
      if (mine !== pollRun) return
      let next: UpdateOutcome
      try {
        next = await store.updateStatus(id, updateKey)
      } catch (e) {
        if (e instanceof ApiError && e.status === 404) {
          toast.error('The update is no longer known to the server')
          outcome.value = null
          updateId.value = newUpdateId() // the old id is spent: sending again must be a new update
          sentWith = null
          return
        }
        continue // a failed poll is not a failed update: ask again
      }
      outcome.value = next
      if (!isPending(next)) {
        emit('changed')
        return
      }
    }
  } finally {
    if (mine === pollRun) polling.value = false
  }
}

async function sendUpdate() {
  let input: unknown
  try {
    input = updateInput.value.trim() ? JSON.parse(updateInput.value) : undefined
  } catch {
    return void toast.error('Input is not valid JSON')
  }
  if (idProblem.value || waitProblem.value) return
  sentWith = { name: updateName.value.trim(), input: updateInput.value.trim() }
  busy.value = true
  outcome.value = null
  try {
    const result = await store.sendUpdate(props.workflow.id, updateName.value.trim(), { input, update_id: updateId.value, timeout_ms: waitMs.value })
    outcome.value = result
    if (isPending(result)) void poll(props.workflow.id, result.update_id)
    else emit('changed')
  } catch (e) {
    toastFailure('Could not send the update', e) // the same update id is kept, so sending again cannot run it twice
  } finally {
    busy.value = false
  }
}
watch(dialog, (d) => {
  if (d !== 'update') pollRun++
})
onBeforeUnmount(() => pollRun++)
</script>

<template>
  <div class="flex flex-wrap items-center gap-2" role="group" aria-label="Lifecycle actions" data-testid="lifecycle-actions">
    <Button variant="outline" size="sm" :disabled="!!reasons.continue" :title="reasons.continue" @click="dialog = 'continue'"><ArrowRightCircle /> Continue as new</Button>
    <Button variant="outline" size="sm" :disabled="!!reasons.replay" :title="reasons.replay" @click="openReplay"><History /> Replay</Button>
    <Button variant="outline" size="sm" :disabled="!!reasons.migrate" :title="reasons.migrate" @click="openMigrate"><Shuffle /> Migrate</Button>
    <Button variant="outline" size="sm" :disabled="!!reasons.update" :title="reasons.update" @click="openUpdate"><Send /> Send update</Button>
    <p v-if="unsupported.length" class="text-xs text-muted-foreground" data-testid="lifecycle-unsupported">This server does not report: {{ unsupported.map((f) => f.replace(/_/g, ' ')).join(', ') }}.</p>
  </div>

  <!-- continue as new -->
  <Dialog :open="dialog === 'continue'" @update:open="(v) => !v && close()">
    <DialogContent>
      <DialogHeader><DialogTitle>Continue as new</DialogTitle><DialogDescription>Closes this run now and starts the next run of the same workflow. Signals, results and attribute changes follow the chain to the open run.</DialogDescription></DialogHeader>
      <form class="grid gap-4" @submit.prevent="continueAsNew">
        <div class="grid gap-1.5">
          <Label for="can-input">Input for the next run (JSON, optional)</Label>
          <Textarea id="can-input" v-model="continueInput" class="font-mono text-xs" rows="5" placeholder="Leave empty to keep this run’s current input" />
        </div>
        <p class="text-xs text-muted-foreground">Refused (409) when the run has finished, is a child of another workflow, or still has activities running.</p>
        <DialogFooter><Button type="submit" :disabled="busy">Continue as new</Button></DialogFooter>
      </form>
    </DialogContent>
  </Dialog>

  <!-- replay -->
  <Dialog :open="dialog === 'replay'" @update:open="(v) => !v && close()">
    <DialogContent class="max-h-[90vh] overflow-y-auto sm:max-w-3xl">
      <DialogHeader><DialogTitle>Replay against the deployed definition</DialogTitle><DialogDescription>Runs the recorded history through the definition registered now. Nothing is changed.</DialogDescription></DialogHeader>
      <p v-if="busy" class="text-sm text-muted-foreground" role="status">Replaying…</p>
      <p v-else-if="replayError" class="rounded-lg border border-danger/40 bg-danger/10 px-3 py-2 text-sm text-danger" role="alert">{{ replayError }}</p>
      <ReplayResultView v-else-if="replayResult" :result="replayResult" />
      <DialogFooter><Button variant="outline" :disabled="busy" @click="runReplay"><GitCompare /> Replay again</Button></DialogFooter>
    </DialogContent>
  </Dialog>

  <!-- migrate -->
  <Dialog :open="dialog === 'migrate'" @update:open="(v) => !v && close()">
    <DialogContent class="max-h-[90vh] overflow-y-auto sm:max-w-3xl">
      <DialogHeader><DialogTitle>Migrate to the latest definition</DialogTitle><DialogDescription>First a dry run: the history is replayed against the newest definition of {{ workflow.name }}. Only a clean replay may migrate.</DialogDescription></DialogHeader>
      <p v-if="busy && !preview" class="text-sm text-muted-foreground" role="status">Checking…</p>
      <p v-else-if="migrateError" class="rounded-lg border border-danger/40 bg-danger/10 px-3 py-2 text-sm text-danger" role="alert">{{ migrateError }}</p>
      <template v-else-if="preview">
        <dl class="grid grid-cols-2 gap-4 text-xs" data-testid="migrate-hashes">
          <div class="min-w-0"><dt class="text-muted-foreground">From</dt><dd class="truncate font-mono">{{ preview.from }}</dd></div>
          <div class="min-w-0"><dt class="text-muted-foreground">To</dt><dd class="truncate font-mono">{{ preview.to }}</dd></div>
        </dl>
        <p v-if="migrated?.migrated" class="rounded-lg border border-success/40 bg-success/10 px-3 py-2 text-sm" role="status" data-testid="migrate-done">Migrated. The run now follows definition {{ migrated.to.slice(0, 12) }}.</p>
        <p v-else-if="alreadyCurrent" class="rounded-lg border px-3 py-2 text-sm text-muted-foreground" role="status">Nothing to migrate: the run is already on the latest definition (or has finished).</p>
        <ReplayResultView v-else :result="preview.replay" />
        <div v-if="diverged && !migrated?.migrated" class="space-y-2 rounded-lg border border-warning/40 bg-warning/10 px-3 py-2 text-sm" data-testid="force-panel">
          <p class="font-medium">Migrating would change what this run does.</p>
          <template v-if="isAdmin">
            <p class="text-muted-foreground">Forcing moves the run onto the new definition in spite of the difference above. The run may then fail, and this cannot be undone.</p>
            <label class="flex items-start gap-2"><Checkbox v-model="forceConfirmed" aria-label="I understand the run may fail after a forced migration" /> <span>I understand the run may fail after a forced migration.</span></label>
          </template>
          <p v-else class="text-muted-foreground">Only an admin can force a migration over a divergence. Ask one, or fix the definition so the replay is clean.</p>
        </div>
      </template>
      <DialogFooter class="gap-2">
        <Button variant="outline" :disabled="busy" @click="runDryRun">Check again</Button>
        <Button v-if="diverged && !migrated?.migrated" variant="destructive" :disabled="busy || !isAdmin || !forceConfirmed" :title="isAdmin ? undefined : 'Needs the admin role'" @click="doMigrate(true)">Force migrate</Button>
        <Button v-else :disabled="busy || !preview || alreadyCurrent || !!migrated?.migrated" @click="doMigrate(false)">Migrate</Button>
      </DialogFooter>
    </DialogContent>
  </Dialog>

  <!-- send an update -->
  <Dialog :open="dialog === 'update'" @update:open="(v) => !v && close()">
    <DialogContent class="max-h-[90vh] overflow-y-auto">
      <DialogHeader><DialogTitle>Send an update</DialogTitle><DialogDescription>A validated request into the running workflow that answers. Which updates exist is part of its definition.</DialogDescription></DialogHeader>
      <form class="grid gap-4" @submit.prevent="sendUpdate">
        <div class="grid gap-1.5"><Label for="upd-name">Update name</Label><Input id="upd-name" v-model="updateName" required placeholder="set_priority" autocomplete="off" /></div>
        <div class="grid gap-1.5"><Label for="upd-input">Input (JSON, optional)</Label><Textarea id="upd-input" v-model="updateInput" class="font-mono text-xs" rows="4" /></div>
        <div class="grid gap-3 sm:grid-cols-2">
          <div class="grid gap-1.5">
            <Label for="upd-id">Update id</Label>
            <div class="flex gap-2">
              <Input id="upd-id" v-model="updateId" class="font-mono text-xs" :aria-invalid="!!idProblem" :aria-describedby="idProblem ? 'upd-id-error' : 'upd-id-help'" />
              <Button type="button" variant="outline" size="sm" :disabled="busy" @click="updateId = newUpdateId()">New</Button>
            </div>
            <p v-if="idProblem" id="upd-id-error" class="text-xs text-danger" role="alert">{{ idProblem }}</p>
            <p v-else id="upd-id-help" class="text-xs text-muted-foreground">Sending the same id again returns the first outcome; it never runs twice.</p>
          </div>
          <div class="grid gap-1.5">
            <Label for="upd-wait">Wait up to (ms)</Label>
            <Input id="upd-wait" v-model.number="waitMs" type="number" min="100" max="30000" step="100" :aria-invalid="!!waitProblem" :aria-describedby="waitProblem ? 'upd-wait-error' : undefined" />
            <p v-if="waitProblem" id="upd-wait-error" class="text-xs text-danger" role="alert">{{ waitProblem }}</p>
          </div>
        </div>
        <UpdateOutcomeView v-if="outcome" :outcome="outcome" :waiting="polling" />
        <DialogFooter class="gap-2">
          <Button v-if="outcome && !isPending(outcome)" type="button" variant="outline" @click="resetUpdate">Send another</Button>
          <Button type="submit" :disabled="busy || polling || !updateName.trim() || !!idProblem || !!waitProblem">Send update</Button>
        </DialogFooter>
      </form>
    </DialogContent>
  </Dialog>
</template>
