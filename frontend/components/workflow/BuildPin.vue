<script setup lang="ts">
import { Boxes, Pin } from 'lucide-vue-next'
import { toast } from 'vue-sonner'
import type { WorkflowDetail } from '~/types/workflow'
import { toastFailure } from '~/utils/errors'
import { NEEDS_ADMIN, pinSummary } from '~/utils/workflowOps'

/** Which build a run is pinned to, whether its workers are there, and (admin) a way to move it. */
const props = defineProps<{ workflow: WorkflowDetail; open: boolean }>()
const emit = defineEmits<{ changed: [] }>()

const store = useWorkflowStore()
const builds = useWorkflowBuildStore()
const { isAdmin } = useRole()

const DEFAULT = '__default'
const summary = computed(() => pinSummary(props.workflow.build, props.workflow.build_status, props.open))
const visible = computed(() => props.workflow.build !== undefined && (!!props.workflow.build || props.open))

const dialog = ref(false)
const target = ref(DEFAULT)
const cascade = ref(false)
const busy = ref(false)
function openDialog() {
  target.value = DEFAULT
  cascade.value = false
  dialog.value = true
  void builds.load(true)
}
const disabledTitle = computed(() => (!isAdmin.value ? NEEDS_ADMIN : !props.open ? 'Only an open run can be re-pinned' : undefined))

async function submit() {
  busy.value = true
  try {
    const result = await store.repin(props.workflow.id, { ...(target.value !== DEFAULT ? { build: target.value } : {}), ...(cascade.value ? { cascade: true } : {}) })
    dialog.value = false
    const where = result.build ? `build ${result.build.id}` : 'no build'
    const run = result.id !== props.workflow.id ? ` (the open run of this chain, ${result.id})` : ''
    if (result.moved) toast.success(`Re-pinned to ${where}`, { description: `New activities go to the workers of that build.${run}` })
    else toast.info(`Already pinned to ${where}`, { description: run ? run.trim() : undefined })
    emit('changed')
  } catch (e) {
    toastFailure('Could not re-pin the run', e)
  } finally {
    busy.value = false
  }
}
</script>

<template>
  <section
    v-if="visible"
    class="flex flex-wrap items-start gap-3 rounded-lg border px-4 py-3 text-sm"
    :class="summary.waiting ? 'border-warning/40 bg-warning/10' : 'bg-muted/30'"
    aria-label="Worker build"
    data-testid="build-pin"
    :data-waiting="summary.waiting ? 'true' : undefined"
  >
    <component :is="workflow.build ? Pin : Boxes" class="mt-0.5 size-4 shrink-0" :class="summary.waiting ? 'text-warning' : 'text-muted-foreground'" aria-hidden="true" />
    <div class="min-w-0 flex-1">
      <p class="flex flex-wrap items-center gap-2 font-medium">
        {{ summary.title }}
        <Badge v-if="workflow.build" variant="muted" class="font-mono">set {{ workflow.build.set }}</Badge>
        <Badge v-if="summary.waiting" variant="warning" class="bg-background" data-testid="build-waiting">waiting for a worker</Badge>
      </p>
      <p v-if="summary.detail" class="text-muted-foreground" data-testid="build-detail">{{ summary.detail }}</p>
    </div>
    <Button variant="outline" size="sm" :disabled="!isAdmin || !open" :title="disabledTitle" @click="openDialog"><Pin /> Re-pin</Button>
  </section>

  <Dialog v-model:open="dialog">
    <DialogContent class="max-h-[90vh] overflow-y-auto">
      <DialogHeader>
        <DialogTitle>Re-pin this run</DialogTitle>
        <DialogDescription>Moves the open run to another build's set. Its waiting activities are sent again to the new set's workers. You are saying that the new build can carry this run's history: the server does not check it, and a wrong choice makes the run fail or wait.</DialogDescription>
      </DialogHeader>
      <RollingDeployNote />
      <form class="grid gap-4" @submit.prevent="submit">
        <div class="grid gap-1.5">
          <Label for="repin-to">Move to</Label>
          <Select v-model="target">
            <SelectTrigger id="repin-to" data-testid="repin-target"><SelectValue /></SelectTrigger>
            <SelectContent>
              <SelectItem :value="DEFAULT">Its workflow's default build</SelectItem>
              <SelectItem v-for="b in builds.builds" :key="b.id" :value="b.id">{{ b.id }} (set {{ b.set }})</SelectItem>
            </SelectContent>
          </Select>
        </div>
        <label class="flex items-start gap-2 text-sm"><Checkbox v-model="cascade" aria-label="Also re-pin the children this run waits for" data-testid="repin-cascade" /> <span>Also re-pin the child workflows it waits for.</span></label>
        <DialogFooter><Button type="submit" :disabled="busy" data-testid="repin-submit">Re-pin</Button></DialogFooter>
      </form>
    </DialogContent>
  </Dialog>
</template>
