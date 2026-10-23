<script setup lang="ts">
import { toast } from 'vue-sonner'
import { getApi } from '~/services/api/registry'
import type { BulkWorkflowAction, BulkWorkflowResult } from '~/types/workflow'
import { BULK_ACTIONS, confirmText, summarizeBulk } from '~/utils/bulkWorkflows'

const props = defineProps<{ ids: string[] }>()
const emit = defineEmits<{ done: []; clear: [] }>()

const { canOperate, operatorTitle } = useRole()
const open = ref(false)
const action = ref<BulkWorkflowAction>('terminate')
const preview = ref<BulkWorkflowResult | null>(null)
const signalName = ref('')
const reason = ref('')
const busy = ref(false)

const request = (dry: boolean) => ({
  action: action.value,
  ids: props.ids,
  dry_run: dry,
  reason: reason.value.trim() || undefined,
  // A dry run needs a name too, but only the real call sends it anywhere.
  signal: action.value === 'signal' ? signalName.value.trim() || (dry ? 'preview' : '') : undefined,
})

async function choose(next: BulkWorkflowAction) {
  action.value = next
  preview.value = null
  open.value = true
  try {
    preview.value = await getApi().workflows.bulk(request(true))
  } catch (e) {
    open.value = false
    toastFailure('Could not check the selection', e)
  }
}

async function confirm() {
  busy.value = true
  try {
    const result = await getApi().workflows.bulk(request(false))
    open.value = false
    const bad = result.failed.length > 0 || result.unattempted.length > 0
    ;(bad ? toast.warning : toast.success)(summarizeBulk(result), result.failed[0] ? { description: result.failed[0].reason } : undefined)
    emit('done')
  } catch (e) {
    toastFailure('The bulk action did not go through', e)
  } finally {
    busy.value = false
  }
}
</script>

<template>
  <div v-if="ids.length" class="flex flex-wrap items-center gap-2 rounded-lg border bg-accent/40 px-3 py-2" role="toolbar" aria-label="Bulk actions for the selected workflows">
    <span class="text-sm font-medium">{{ ids.length }} selected</span>
    <Button v-for="a in BULK_ACTIONS" :key="a.action" size="sm" variant="outline" :disabled="!canOperate" :title="operatorTitle" @click="choose(a.action)">{{ a.label }}</Button>
    <Button size="sm" variant="ghost" @click="emit('clear')">Clear</Button>
  </div>

  <Dialog v-model:open="open">
    <DialogContent>
      <DialogHeader>
        <DialogTitle>{{ confirmText(action, preview) }}</DialogTitle>
        <DialogDescription>This is checked first without changing anything. Runs that already finished are left alone.</DialogDescription>
      </DialogHeader>
      <div v-if="action === 'signal'" class="grid gap-1.5"><Label for="bulk-signal">Signal name</Label><Input id="bulk-signal" v-model="signalName" required /></div>
      <div v-if="action === 'terminate' || action === 'cancel'" class="grid gap-1.5"><Label for="bulk-reason">Reason (optional)</Label><Input id="bulk-reason" v-model="reason" maxlength="500" /></div>
      <DialogFooter>
        <Button variant="outline" @click="open = false">Back</Button>
        <Button :disabled="!canOperate || busy || !preview || preview.matched === 0 || (action === 'signal' && !signalName.trim())" @click="confirm">Confirm</Button>
      </DialogFooter>
    </DialogContent>
  </Dialog>
</template>
