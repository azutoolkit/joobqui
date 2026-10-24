<script setup lang="ts">
import { Ban, Radio, RotateCcw, Search, Square } from 'lucide-vue-next'
import { toast } from 'vue-sonner'
import type { WorkflowDetail } from '~/types/workflow'
import { toastFailure } from '~/utils/errors'
import { openRunOf } from '~/utils/workflowLifecycle'

const props = defineProps<{ workflow: WorkflowDetail; open: boolean }>()
const router = useRouter()
const store = useWorkflowStore()
const { supports } = useCapabilities()
const { canOperate, operatorTitle } = useRole()

const dialog = ref<'signal' | 'query' | 'terminate' | 'cancel' | null>(null)
const close = () => (dialog.value = null)
const signalName = ref('')
const signalPayload = ref('')
const queryName = ref('')
const queryResult = ref<unknown>(undefined)
const busy = ref(false)

async function run(label: string, action: () => Promise<unknown>, done?: () => void) {
  busy.value = true
  try {
    await action()
    toast.success(label)
    done?.()
  } catch (e) {
    toastFailure(`${label.replace(/ (sent|started|requested|terminated)$/, '')} failed`, e)
  } finally {
    busy.value = false
  }
}

function sendSignal() {
  let payload: unknown
  try {
    payload = signalPayload.value.trim() ? JSON.parse(signalPayload.value) : undefined
  } catch {
    return void toast.error('Payload is not valid JSON')
  }
  void run('Signal sent', () => store.signal(props.workflow.id, signalName.value.trim(), payload), close)
}
// Judged on the real, live status: scrubbing into the past must not offer to re-drive a running workflow.
const continued = computed(() => props.workflow.status === 'continued_as_new')
const redrivable = computed(() => store.live && !store.isOpen && props.workflow.status !== 'completed' && !continued.value)
/** Terminate and cancel sent to a run that continued as new act on the chain's open run. */
const redirect = computed(() => (continued.value && store.live ? openRunOf(store.chain) : null))
const canAct = computed(() => props.open || !!redirect.value)
const actTitle = computed(() => operatorTitle.value ?? (redirect.value ? `This run continued as new: acts on its open run, ${redirect.value.id}` : undefined))
async function actOn(what: 'terminate' | 'cancel') {
  if (!redirect.value) return what === 'terminate' ? store.terminate(props.workflow.id) : store.cancel(props.workflow.id)
  // No provisional event here: the run on screen is closed and must stay as it is.
  await useJoobqApi().workflows[what](redirect.value.id)
  void store.open(props.workflow.id, true)
}
const redrive = () => run('Re-driven', async () => {
  const next = await store.redrive(props.workflow.id)
  await router.push(`/workflows/${encodeURIComponent(next.id)}`)
})
defineExpose({ openSignal: () => props.open && canOperate.value && supports('signals') && (dialog.value = 'signal') })
const runQuery = () => run('Query ran', async () => (queryResult.value = await store.query(props.workflow.id, queryName.value)))
</script>

<template>
  <div class="flex flex-wrap items-center gap-2">
    <Button v-if="supports('signals')" variant="outline" size="sm" :disabled="!open || !canOperate" :title="operatorTitle" @click="dialog = 'signal'"><Radio /> Signal</Button>
    <Button v-if="supports('queries')" variant="outline" size="sm" @click="queryResult = undefined; dialog = 'query'"><Search /> Query</Button>
    <Button variant="outline" size="sm" :disabled="!canAct || (workflow.cancel_requested && !redirect) || !canOperate" :title="actTitle" @click="dialog = 'cancel'"><Ban /> Cancel</Button>
    <Button variant="destructive" size="sm" :disabled="!canAct || !canOperate" :title="actTitle" @click="dialog = 'terminate'"><Square /> Terminate</Button>
    <Button v-if="redrivable" size="sm" :disabled="busy || !canOperate" :title="operatorTitle" @click="redrive"><RotateCcw /> Re-drive</Button>
  </div>

  <Dialog :open="dialog === 'signal'" @update:open="(v) => !v && close()">
    <DialogContent>
      <DialogHeader><DialogTitle>Send a signal</DialogTitle><DialogDescription>Delivered to {{ workflow.name }}; a waiting step consumes it.</DialogDescription></DialogHeader>
      <form class="grid gap-4" @submit.prevent="sendSignal">
        <div class="grid gap-1.5"><Label for="sig-name">Signal name</Label><Input id="sig-name" v-model="signalName" required placeholder="approve" /></div>
        <div class="grid gap-1.5"><Label for="sig-payload">Payload (JSON, optional)</Label><Textarea id="sig-payload" v-model="signalPayload" class="font-mono text-xs" rows="4" /></div>
        <DialogFooter><Button type="submit" :disabled="busy || !signalName.trim()">Send</Button></DialogFooter>
      </form>
    </DialogContent>
  </Dialog>

  <Dialog :open="dialog === 'query'" @update:open="(v) => !v && close()">
    <DialogContent>
      <DialogHeader><DialogTitle>Run a query</DialogTitle><DialogDescription>Read-only; nothing is written to the history.</DialogDescription></DialogHeader>
      <form class="grid gap-4" @submit.prevent="runQuery">
        <div class="grid gap-1.5">
          <Label for="query-name">Query</Label>
          <Input id="query-name" v-model="queryName" list="query-names" required placeholder="status" />
          <datalist id="query-names"><option v-for="q in workflow.queries" :key="q" :value="q" /></datalist>
        </div>
        <JsonViewer v-if="queryResult !== undefined" :value="queryResult" max-height="14rem" />
        <DialogFooter><Button type="submit" :disabled="busy || !queryName.trim()">Run</Button></DialogFooter>
      </form>
    </DialogContent>
  </Dialog>

  <AlertDialog :open="dialog === 'cancel'" @update:open="(v) => !v && close()">
    <AlertDialogContent>
      <AlertDialogHeader><AlertDialogTitle>Cancel this workflow?</AlertDialogTitle><AlertDialogDescription><template v-if="redirect">This run continued as new, so this acts on its open run, {{ redirect.id }}. </template>No new steps start. Completed steps that can be undone are compensated, then the workflow ends cancelled.</AlertDialogDescription></AlertDialogHeader>
      <AlertDialogFooter>
        <AlertDialogCancel>Keep running</AlertDialogCancel>
        <AlertDialogAction variant="default" @click="run('Cancel requested', () => actOn('cancel'), close)">Cancel workflow</AlertDialogAction>
      </AlertDialogFooter>
    </AlertDialogContent>
  </AlertDialog>

  <AlertDialog :open="dialog === 'terminate'" @update:open="(v) => !v && close()">
    <AlertDialogContent>
      <AlertDialogHeader><AlertDialogTitle>Terminate this workflow?</AlertDialogTitle><AlertDialogDescription><template v-if="redirect">This run continued as new, so this acts on its open run, {{ redirect.id }}. </template>It stops at once and nothing is undone: finished steps stay finished and running ones are abandoned. This cannot be reversed.</AlertDialogDescription></AlertDialogHeader>
      <AlertDialogFooter>
        <AlertDialogCancel>Keep running</AlertDialogCancel>
        <AlertDialogAction @click="run('Workflow terminated', () => actOn('terminate'), close)">Terminate</AlertDialogAction>
      </AlertDialogFooter>
    </AlertDialogContent>
  </AlertDialog>
</template>
