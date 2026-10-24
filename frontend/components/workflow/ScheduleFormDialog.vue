<script setup lang="ts">
import { PlusCircle, Trash2 } from 'lucide-vue-next'
import { toast } from 'vue-sonner'
import type { WorkflowSchedule } from '~/types/workflowFeatures'
import { toastFailure } from '~/utils/errors'
import {
  blankForm, formFromSchedule, formToInput, OVERLAP, OVERLAP_POLICIES, validateForm, type IntervalUnit, type ScheduleForm,
} from '~/utils/workflowSchedule'

/** Create (no `schedule`) or edit a workflow schedule. Admin only: the server refuses anyone else, and the page does not offer it. */
const props = defineProps<{ open: boolean; schedule: WorkflowSchedule | null }>()
const emit = defineEmits<{ 'update:open': [open: boolean]; saved: [schedule: WorkflowSchedule] }>()

const store = useWorkflowScheduleStore()
const attrs = useWorkflowAttributeStore()
const mode = computed(() => (props.schedule ? 'edit' : 'create'))
const form = ref<ScheduleForm>(blankForm())
/** The form as it was filled from the stored schedule: an edit sends only what differs from it. */
const baseline = ref<ScheduleForm | undefined>()
const touched = ref(false)
const busy = ref(false)
const UNITS: IntervalUnit[] = ['seconds', 'minutes', 'hours', 'days']

watch(() => props.open, (open) => {
  if (!open) return
  void attrs.load()
  form.value = props.schedule ? formFromSchedule(props.schedule) : blankForm()
  baseline.value = props.schedule ? formFromSchedule(props.schedule) : undefined
  touched.value = false
})

const errors = computed(() => validateForm(form.value, mode.value, attrs.items))
const hasErrors = computed(() => Object.keys(errors.value).length > 0)
const show = (key: keyof typeof errors.value) => (touched.value ? errors.value[key] : undefined)
const unusedAttrs = computed(() => attrs.writable.filter((d) => !form.value.attributes.some((a) => a.name === d.name)))
const typeOf = (name: string) => attrs.byName(name)?.type ?? 'keyword'

function addAttribute() {
  const d = unusedAttrs.value[0]
  if (d) form.value.attributes.push({ name: d.name, value: d.type === 'bool' ? 'true' : '' })
}

async function save() {
  touched.value = true
  if (hasErrors.value) return
  busy.value = true
  try {
    const body = formToInput(form.value, mode.value, attrs.items, baseline.value)
    if (props.schedule && Object.keys(body).length === 0) {
      toast.info('Nothing changed')
      emit('update:open', false)
      return
    }
    const saved = props.schedule ? await store.update(props.schedule.id, body) : await store.create(body)
    toast.success(props.schedule ? `Saved ${saved.id}` : `Created ${saved.id}`)
    emit('saved', saved)
    emit('update:open', false)
  } catch (e) {
    toastFailure(props.schedule ? 'Could not save the schedule' : 'Could not create the schedule', e)
  } finally {
    busy.value = false
  }
}
</script>

<template>
  <Dialog :open="open" @update:open="(v) => emit('update:open', v)">
    <DialogContent class="max-h-[92vh] overflow-y-auto sm:max-w-2xl">
      <DialogHeader>
        <DialogTitle>{{ schedule ? `Edit ${schedule.id}` : 'New workflow schedule' }}</DialogTitle>
        <DialogDescription>Starts a run of a workflow on a timetable. A change to the timing recomputes the next fire time from now.</DialogDescription>
      </DialogHeader>
      <form class="grid gap-4" novalidate @submit.prevent="save">
        <div class="grid gap-3 sm:grid-cols-2">
          <div class="grid gap-1.5">
            <Label for="ws-id">Id</Label>
            <Input id="ws-id" v-model="form.id" :disabled="mode === 'edit'" placeholder="nightly-reconcile" autocomplete="off" :aria-invalid="!!show('id')" :aria-describedby="show('id') ? 'ws-id-error' : undefined" />
            <p v-if="show('id')" id="ws-id-error" class="text-xs text-danger" role="alert">{{ show('id') }}</p>
          </div>
          <div class="grid gap-1.5">
            <Label for="ws-workflow">Workflow</Label>
            <Input id="ws-workflow" v-model="form.workflow" placeholder="etl-pipeline" autocomplete="off" :aria-invalid="!!show('workflow')" :aria-describedby="show('workflow') ? 'ws-workflow-error' : undefined" />
            <p v-if="show('workflow')" id="ws-workflow-error" class="text-xs text-danger" role="alert">{{ show('workflow') }}</p>
          </div>
        </div>

        <fieldset class="grid gap-3 rounded-lg border p-3">
          <legend class="px-1 text-sm font-medium">When</legend>
          <div class="flex gap-4" role="radiogroup" aria-label="Kind of timetable">
            <label class="flex items-center gap-2 text-sm"><input v-model="form.kind" type="radio" value="cron" class="accent-primary"> Cron</label>
            <label class="flex items-center gap-2 text-sm"><input v-model="form.kind" type="radio" value="interval" class="accent-primary"> Every interval</label>
          </div>
          <div v-if="form.kind === 'cron'" class="grid gap-3 sm:grid-cols-2">
            <div class="grid gap-1.5">
              <Label for="ws-cron">Cron expression</Label>
              <Input id="ws-cron" v-model="form.cron" class="font-mono" placeholder="0 9 * * mon-fri" autocomplete="off" :aria-invalid="!!show('cron')" aria-describedby="ws-cron-help" />
              <p id="ws-cron-help" class="text-xs" :class="show('cron') ? 'text-danger' : 'text-muted-foreground'" :role="show('cron') ? 'alert' : undefined">{{ show('cron') ?? 'Five fields (minute hour day month weekday), names allowed, or @daily and the like.' }}</p>
            </div>
            <div class="grid gap-1.5">
              <Label for="ws-tz">Time zone</Label>
              <Input id="ws-tz" v-model="form.timezone" placeholder="UTC" autocomplete="off" :aria-invalid="!!show('timezone')" :aria-describedby="show('timezone') ? 'ws-tz-error' : undefined" />
              <p v-if="show('timezone')" id="ws-tz-error" class="text-xs text-danger" role="alert">{{ show('timezone') }}</p>
            </div>
          </div>
          <div v-else class="grid gap-1.5">
            <Label for="ws-interval">Every</Label>
            <div class="flex gap-2">
              <Input id="ws-interval" v-model="form.intervalValue" inputmode="numeric" class="w-28" :aria-invalid="!!show('interval')" :aria-describedby="show('interval') ? 'ws-interval-error' : undefined" />
              <Select v-model="form.intervalUnit">
                <SelectTrigger class="w-36" aria-label="Interval unit"><SelectValue /></SelectTrigger>
                <SelectContent><SelectItem v-for="u in UNITS" :key="u" :value="u">{{ u }}</SelectItem></SelectContent>
              </Select>
            </div>
            <p v-if="show('interval')" id="ws-interval-error" class="text-xs text-danger" role="alert">{{ show('interval') }}</p>
            <p v-else class="text-xs text-muted-foreground">From 1 second to 366 days, counted from the start time (or from creation).</p>
          </div>
        </fieldset>

        <fieldset class="grid gap-3 rounded-lg border p-3">
          <legend class="px-1 text-sm font-medium">If a run is still open when the next is due</legend>
          <div class="grid gap-1.5">
            <Label for="ws-overlap">Overlap policy</Label>
            <Select v-model="form.overlap">
              <SelectTrigger id="ws-overlap"><SelectValue /></SelectTrigger>
              <SelectContent><SelectItem v-for="o in OVERLAP_POLICIES" :key="o" :value="o">{{ OVERLAP[o].label }}</SelectItem></SelectContent>
            </Select>
            <p class="text-xs text-muted-foreground">{{ OVERLAP[form.overlap].help }}</p>
          </div>
          <div class="grid gap-3 sm:grid-cols-3">
            <div class="grid gap-1.5">
              <Label for="ws-catchup">Catch-up window (s)</Label>
              <Input id="ws-catchup" v-model="form.catchupSeconds" inputmode="numeric" :aria-invalid="!!show('catchup')" aria-describedby="ws-catchup-help" />
              <p id="ws-catchup-help" class="text-xs" :class="show('catchup') ? 'text-danger' : 'text-muted-foreground'">{{ show('catchup') ?? 'Fire times missed during downtime that are younger still run.' }}</p>
            </div>
            <div class="grid gap-1.5">
              <Label for="ws-jitter">Jitter (s)</Label>
              <Input id="ws-jitter" v-model="form.jitterSeconds" inputmode="numeric" :aria-invalid="!!show('jitter')" aria-describedby="ws-jitter-help" />
              <p id="ws-jitter-help" class="text-xs" :class="show('jitter') ? 'text-danger' : 'text-muted-foreground'">{{ show('jitter') ?? 'Delays each start by a fixed amount below this.' }}</p>
            </div>
            <div class="grid gap-1.5">
              <Label for="ws-max">Max runs</Label>
              <Input id="ws-max" v-model="form.maxRuns" inputmode="numeric" placeholder="no limit" :aria-invalid="!!show('maxRuns')" aria-describedby="ws-max-help" />
              <p id="ws-max-help" class="text-xs" :class="show('maxRuns') ? 'text-danger' : 'text-muted-foreground'">{{ show('maxRuns') ?? 'Completed after this many started runs.' }}</p>
            </div>
          </div>
          <div class="grid gap-3 sm:grid-cols-2">
            <div class="grid gap-1.5">
              <Label for="ws-start">Start at (optional)</Label>
              <Input id="ws-start" v-model="form.startAt" placeholder="2026-12-01 or 2026-12-01T09:30Z" :aria-invalid="!!show('startAt')" :aria-describedby="show('startAt') ? 'ws-start-error' : undefined" />
              <p v-if="show('startAt')" id="ws-start-error" class="text-xs text-danger" role="alert">{{ show('startAt') }}</p>
            </div>
            <div class="grid gap-1.5">
              <Label for="ws-end">End at (optional)</Label>
              <Input id="ws-end" v-model="form.endAt" placeholder="2027-01-01" :aria-invalid="!!show('endAt') || !!show('window')" :aria-describedby="show('endAt') || show('window') ? 'ws-end-error' : undefined" />
              <p v-if="show('endAt') || show('window')" id="ws-end-error" class="text-xs text-danger" role="alert">{{ show('endAt') ?? show('window') }}</p>
            </div>
          </div>
          <p class="text-xs text-muted-foreground">Dates without an offset are read as UTC.</p>
        </fieldset>

        <div class="grid gap-1.5">
          <Label for="ws-input">Input of each run (JSON)</Label>
          <Textarea id="ws-input" v-model="form.inputText" class="font-mono text-xs" rows="4" :disabled="form.inputLocked" :aria-invalid="!!show('input')" :aria-describedby="show('input') ? 'ws-input-error' : undefined" />
          <p v-if="form.inputLocked" class="text-xs text-muted-foreground">The stored input holds hidden values (<EncryptedChip label="hidden" />), so it cannot be edited here; saving leaves it as it is.</p>
          <p v-if="show('input')" id="ws-input-error" class="text-xs text-danger" role="alert">{{ show('input') }}</p>
        </div>

        <fieldset class="grid gap-2 rounded-lg border p-3">
          <legend class="px-1 text-sm font-medium">Search attributes of each run</legend>
          <p v-if="form.attributesLocked" class="text-xs text-muted-foreground">Some stored attributes are hidden or sealed, so the attributes cannot be edited here; saving leaves them as they are.</p>
          <div v-for="(a, i) in form.attributesLocked ? [] : form.attributes" :key="i" class="grid grid-cols-[10rem_minmax(0,1fr)_auto] items-center gap-2">
            <Select :model-value="a.name" @update:model-value="(v) => { a.name = String(v); a.value = typeOf(a.name) === 'bool' ? 'true' : '' }">
              <SelectTrigger :aria-label="`Attribute ${i + 1}`"><SelectValue /></SelectTrigger>
              <SelectContent><SelectItem v-for="d in [...unusedAttrs, attrs.byName(a.name)].filter((x) => !!x)" :key="d!.name" :value="d!.name">{{ d!.name }} ({{ d!.type }})</SelectItem></SelectContent>
            </Select>
            <Select v-if="typeOf(a.name) === 'bool'" v-model="a.value">
              <SelectTrigger :aria-label="`Value of ${a.name}`"><SelectValue /></SelectTrigger>
              <SelectContent><SelectItem value="true">true</SelectItem><SelectItem value="false">false</SelectItem></SelectContent>
            </Select>
            <Input v-else v-model="a.value" :aria-label="`Value of ${a.name}`" :placeholder="typeOf(a.name) === 'time' ? '2026-12-01T09:30Z' : ''" />
            <Button type="button" variant="ghost" size="icon-sm" :aria-label="`Remove ${a.name}`" @click="form.attributes.splice(i, 1)"><Trash2 /></Button>
          </div>
          <p v-if="show('attributes')" class="text-xs text-danger" role="alert">{{ show('attributes') }}</p>
          <div><Button type="button" variant="outline" size="sm" :disabled="form.attributesLocked || unusedAttrs.length === 0" @click="addAttribute"><PlusCircle /> Add attribute</Button></div>
        </fieldset>

        <div class="grid gap-1.5"><Label for="ws-note">Note (optional)</Label><Input id="ws-note" v-model="form.note" maxlength="200" /></div>
        <label v-if="mode === 'create'" class="flex items-center gap-2 text-sm"><Switch v-model="form.paused" aria-label="Create paused" /> Create paused</label>

        <DialogFooter><Button type="submit" :disabled="busy || (touched && hasErrors)">{{ schedule ? 'Save changes' : 'Create schedule' }}</Button></DialogFooter>
      </form>
    </DialogContent>
  </Dialog>
</template>
