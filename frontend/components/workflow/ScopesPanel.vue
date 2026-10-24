<script setup lang="ts">
import { Ban, ShieldCheck, TriangleAlert } from 'lucide-vue-next'
import { toast } from 'vue-sonner'
import type { WorkflowDetail, WorkflowScope } from '~/types/workflow'
import { formatDateTime } from '~/utils/format'
import { charCount, REASON_MAX, SCOPE_STATUS, SHIELDED_TEXT, scopeCancelBlock, scopeCancelFailure, scopeTimeout, scopeTrigger, validateReason } from '~/utils/workflowOps'

/** The cancellation scopes of a run: where each stands, and (operator) a way to cancel one while the rest of the workflow goes on. */
const props = defineProps<{ workflow: WorkflowDetail; open: boolean; live: boolean }>()
const emit = defineEmits<{ changed: [] }>()

const store = useWorkflowStore()
const { canOperate } = useRole()

const scopes = computed(() => props.workflow.scopes ?? [])
const stepStatus = (id: string) => props.workflow.steps.find((s) => s.id === id)?.status ?? 'pending'
const blocked = (scope: WorkflowScope) => scopeCancelBlock(scope, { open: props.open, cancelRequested: props.workflow.cancel_requested, live: props.live }, canOperate.value)

const target = ref<WorkflowScope | null>(null)
const reason = ref('')
const busy = ref(false)
const problem = computed(() => validateReason(reason.value))
function openDialog(scope: WorkflowScope) {
  target.value = scope
  reason.value = ''
}

async function submit() {
  const scope = target.value
  if (!scope || problem.value) return
  busy.value = true
  try {
    await store.cancelScope(props.workflow.id, scope.id, reason.value.trim() || undefined)
    target.value = null
    toast.success(`Cancelling scope ${scope.id}`, { description: 'Its steps are stopped and completed ones are undone, newest first. The rest of the workflow goes on.' })
    emit('changed')
  } catch (e) {
    const failure = scopeCancelFailure(e)
    toast.error(failure.title, failure.description ? { description: failure.description } : undefined)
    if (failure.refresh) {
      target.value = null
      emit('changed')
    }
  } finally {
    busy.value = false
  }
}
</script>

<template>
  <section class="space-y-3" aria-labelledby="scopes-heading" data-testid="scopes-panel">
    <div>
      <h2 id="scopes-heading" class="text-sm font-semibold">Cancellation scopes</h2>
      <p class="text-xs text-muted-foreground">A scope groups steps that can be cancelled as a unit while the rest of the workflow goes on. A non-cancellable scope is shielded cleanup that still runs when the workflow ends badly.</p>
    </div>
    <ul class="grid gap-3 md:grid-cols-2 xl:grid-cols-3">
      <li v-for="scope in scopes" :key="scope.id" class="flex flex-col gap-2 rounded-lg border p-3 text-sm" :data-testid="`scope-${scope.id}`" :data-status="scope.status">
        <div class="flex flex-wrap items-center gap-2">
          <span class="font-mono font-medium">{{ scope.id }}</span>
          <Badge :variant="SCOPE_STATUS[scope.status].tone" :data-testid="`scope-status-${scope.id}`">{{ SCOPE_STATUS[scope.status].label }}</Badge>
          <Badge v-if="scope.non_cancellable" variant="compensated" :title="SHIELDED_TEXT"><ShieldCheck /> non-cancellable</Badge>
        </div>
        <dl class="grid grid-cols-2 gap-x-3 gap-y-1 text-xs">
          <div><dt class="text-muted-foreground">Timeout</dt><dd>{{ scopeTimeout(scope) }}</dd></div>
          <div v-if="scope.started_at"><dt class="text-muted-foreground">Started</dt><dd>{{ formatDateTime(scope.started_at) }}</dd></div>
          <div v-if="scope.closed_at"><dt class="text-muted-foreground">Closed</dt><dd>{{ formatDateTime(scope.closed_at) }}</dd></div>
        </dl>
        <ul class="flex flex-wrap gap-1" :aria-label="`Steps of ${scope.id}`">
          <li v-for="id in scope.steps" :key="id"><Badge variant="muted" class="font-mono">{{ id }} · {{ stepStatus(id).replace(/_/g, ' ') }}</Badge></li>
        </ul>
        <p v-if="scope.cancel_trigger" class="text-xs" :data-testid="`scope-reason-${scope.id}`">
          {{ scope.status === 'cancelling' ? 'Being cancelled' : 'Cancelled' }} {{ scopeTrigger(scope) }}<template v-if="scope.cancel_reason">: <q class="break-words">{{ scope.cancel_reason }}</q></template><template v-else>: scope cancelled</template>.
        </p>
        <p v-if="scope.compensation_incomplete" class="flex items-start gap-1.5 rounded-md border border-warning/40 bg-warning/10 px-2 py-1.5 text-xs" role="status" :data-testid="`scope-failed-${scope.id}`">
          <TriangleAlert class="mt-0.5 size-3.5 shrink-0 text-warning" aria-hidden="true" />
          <span>A compensation failed<template v-if="scope.failed_compensation"> (<span class="font-mono">{{ scope.failed_compensation }}</span>)</template>: the scope ended without undoing everything.</span>
        </p>
        <div class="mt-auto pt-1">
          <Button variant="outline" size="sm" :disabled="!!blocked(scope)" :title="blocked(scope) ?? undefined" :aria-label="`Cancel scope ${scope.id}`" :data-testid="`cancel-scope-${scope.id}`" @click="openDialog(scope)"><Ban /> Cancel scope</Button>
        </div>
      </li>
    </ul>
  </section>

  <Dialog :open="!!target" @update:open="(v) => !v && (target = null)">
    <DialogContent>
      <DialogHeader>
        <DialogTitle>Cancel scope {{ target?.id }}?</DialogTitle>
        <DialogDescription>Steps that have not started are cancelled, timers are dropped and child workflows are asked to cancel. Activities already running are waited for, then the scope's completed steps that can be undone are undone, newest first. The rest of the workflow goes on.</DialogDescription>
      </DialogHeader>
      <form class="grid gap-4" @submit.prevent="submit">
        <div class="grid gap-1.5">
          <Label for="scope-reason">Reason (optional)</Label>
          <Textarea id="scope-reason" v-model="reason" rows="3" :aria-invalid="!!problem" aria-describedby="scope-reason-help" data-testid="scope-reason-input" />
          <p id="scope-reason-help" class="text-xs" :class="problem ? 'text-danger' : 'text-muted-foreground'" :role="problem ? 'alert' : undefined">
            <template v-if="problem">{{ problem }}</template>
            <template v-else>The reason is kept in the workflow history and the audit trail, where only obvious <span class="font-mono">key=value</span> secrets are masked. Do not enter passwords, tokens or other secrets. {{ charCount(reason) }}/{{ REASON_MAX }}</template>
          </p>
        </div>
        <DialogFooter><Button type="submit" :disabled="busy || !!problem" data-testid="scope-cancel-submit">Cancel scope</Button></DialogFooter>
      </form>
    </DialogContent>
  </Dialog>
</template>
