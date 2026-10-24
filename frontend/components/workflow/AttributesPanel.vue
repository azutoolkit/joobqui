<script setup lang="ts">
import { PlusCircle, Tags, Trash2 } from 'lucide-vue-next'
import { toast } from 'vue-sonner'
import type { AttributeValues, WorkflowDetail } from '~/types/workflow'
import type { AttributeType } from '~/types/workflowFeatures'
import { ATTRIBUTE_TYPES, toAttributeValue, validateAttributeName, validateValue } from '~/utils/attributes'

/** The run's search attributes, an editor for an open run (operator) and the registration of a new name (admin). */
const props = defineProps<{ workflow: WorkflowDetail; open: boolean }>()
const emit = defineEmits<{ changed: [id: string] }>()

const store = useWorkflowStore()
const attrs = useWorkflowAttributeStore()
const { canOperate, operatorTitle, isAdmin } = useRole()
const router = useRouter()

const current = computed<AttributeValues>(() => props.workflow.attributes ?? {})
const entries = computed(() => Object.entries(current.value))
const system = computed(() => entries.value.filter(([n]) => attrs.byName(n)?.system))
const editable = computed(() => entries.value.filter(([n]) => !attrs.byName(n)?.system))
const canEdit = computed(() => props.open && canOperate.value)
const editTitle = computed(() => operatorTitle.value ?? (props.open ? undefined : 'Only an open run can change its attributes'))

// ---- editor -----------------------------------------------------------------------------------------------------
const editing = ref(false)
interface Row { name: string; value: string; fresh: boolean }
const rows = ref<Row[]>([])
const removed = ref(new Set<string>())
const busy = ref(false)
const touched = ref(false)

function startEditing() {
  void attrs.load()
  rows.value = editable.value.map(([name, value]) => ({ name, value: String(value), fresh: false }))
  removed.value = new Set()
  touched.value = false
  editing.value = true
}
// A sealed or hidden value cannot be edited (the console does not have it): only its removal is offered.
const locked = (row: Row) => row.value === '[encrypted]' || row.value === '[redacted]' || attrs.byName(row.name)?.masked === true
const typeOf = (name: string): AttributeType => attrs.byName(name)?.type ?? 'keyword'
/** The names a new row may take: unused ones, and its own. */
const pickable = (row: Row) => attrs.writable.filter((d) => d.name === row.name || (!d.masked && !rows.value.some((r) => r.name === d.name)))
// A hidden name (api_token...) cannot be shown back, so it is not offered for a row that would show nothing.
const unusedNames = computed(() => attrs.writable.filter((d) => !d.masked && !rows.value.some((r) => r.name === d.name)))
const addRow = () => {
  const d = unusedNames.value[0]
  if (d) rows.value = [...rows.value, { name: d.name, value: d.type === 'bool' ? 'true' : '', fresh: true }]
}
const toggleRemove = (name: string) => {
  const next = new Set(removed.value)
  if (!next.delete(name)) next.add(name)
  removed.value = next
}
const rowError = (r: Row): string | null => (locked(r) || removed.value.has(r.name) ? null : validateValue(typeOf(r.name), r.value, attrs.limits.max_keyword_bytes))
const total = computed(() => rows.value.filter((r) => !removed.value.has(r.name)).length + system.value.length)
const tooMany = computed(() => total.value > attrs.limits.max_per_workflow)
const diff = computed(() => {
  const set: AttributeValues = {}
  for (const r of rows.value) {
    if (removed.value.has(r.name) || locked(r)) continue
    const value = toAttributeValue(typeOf(r.name), r.value)
    if (r.fresh || current.value[r.name] !== value) set[r.name] = value
  }
  return { set, remove: [...removed.value] }
})
const nothingToSave = computed(() => Object.keys(diff.value.set).length === 0 && diff.value.remove.length === 0)
const invalid = computed(() => rows.value.some((r) => rowError(r) !== null) || tooMany.value)

async function save() {
  touched.value = true
  if (invalid.value || nothingToSave.value) return
  busy.value = true
  try {
    const result = await store.upsertAttributes(props.workflow.id, diff.value)
    editing.value = false
    toast.success('Attributes saved')
    if (result.id !== props.workflow.id) {
      toast.info('The run had moved on', { description: `Changed the attributes of ${result.id}.` })
      await router.push(`/workflows/${encodeURIComponent(result.id)}`)
    } else emit('changed', result.id)
  } catch (e) {
    toastFailure('Could not save the attributes', e)
  } finally {
    busy.value = false
  }
}

// ---- registering a new name (admin) -------------------------------------------------------------------------------------
const registering = ref(false)
const newName = ref('')
const newType = ref<AttributeType>('keyword')
const nameProblem = computed(() => (newName.value ? validateAttributeName(newName.value) : null))
async function register() {
  if (!newName.value || nameProblem.value) return
  busy.value = true
  try {
    const def = await attrs.register(newName.value, newType.value)
    toast.success(`Registered ${def.name} (${def.type})`, { description: 'The type is final and the name cannot be removed.' })
    registering.value = false
    newName.value = ''
  } catch (e) {
    toastFailure('Could not register the attribute', e)
  } finally {
    busy.value = false
  }
}
</script>

<template>
  <Card data-testid="attributes-panel">
    <CardHeader class="flex-row items-center justify-between gap-2">
      <CardTitle class="flex items-center gap-2"><Tags class="size-4" aria-hidden="true" /> Search attributes <Badge variant="muted">{{ entries.length }}</Badge></CardTitle>
      <div class="flex flex-wrap items-center gap-2">
        <Button v-if="isAdmin" variant="ghost" size="sm" @click="registering = true; void attrs.load()"><PlusCircle /> Register name</Button>
        <Button variant="outline" size="sm" :disabled="!canEdit" :title="editTitle" @click="startEditing">Edit</Button>
      </div>
    </CardHeader>
    <CardContent>
      <dl v-if="entries.length" class="grid grid-cols-1 gap-x-6 gap-y-2 sm:grid-cols-2 lg:grid-cols-3">
        <div v-for="[name, value] in entries" :key="name" class="min-w-0">
          <dt class="flex items-center gap-1.5 text-xs text-muted-foreground">
            {{ name }} <span class="rounded bg-muted px-1 text-[10px]">{{ attrs.byName(name)?.type ?? '?' }}</span>
            <span v-if="attrs.byName(name)?.system" class="text-[10px]" title="Set by the engine; cannot be edited">engine</span>
          </dt>
          <dd><AttributeValue :value="value" :def="attrs.byName(name)" /></dd>
        </div>
      </dl>
      <p v-else class="text-sm text-muted-foreground">This run has no search attributes.</p>
    </CardContent>
  </Card>

  <Dialog v-model:open="editing">
    <DialogContent class="sm:max-w-2xl">
      <DialogHeader><DialogTitle>Edit search attributes</DialogTitle><DialogDescription>Saved as one event in the run’s history. Sealed and hidden values cannot be read back, so they can be removed but not edited.</DialogDescription></DialogHeader>
      <form class="grid max-h-[60vh] gap-3 overflow-y-auto pr-1" @submit.prevent="save">
        <div v-for="(row, i) in rows" :key="i" class="grid gap-1" :class="removed.has(row.name) && 'opacity-50'">
          <div class="grid grid-cols-[minmax(0,1fr)_auto] items-end gap-2">
            <div class="grid gap-1.5">
              <Select v-if="row.fresh" :model-value="row.name" @update:model-value="(v) => { row.name = String(v); row.value = typeOf(row.name) === 'bool' ? 'true' : '' }">
                <SelectTrigger :aria-label="`Attribute of new row ${i + 1}`"><SelectValue /></SelectTrigger>
                <SelectContent><SelectItem v-for="d in pickable(row)" :key="d.name" :value="d.name">{{ d.name }} ({{ d.type }})</SelectItem></SelectContent>
              </Select>
              <Label v-else :for="`attr-${i}`" class="flex items-center gap-1.5">{{ row.name }} <span class="rounded bg-muted px-1 text-[10px] font-normal text-muted-foreground">{{ typeOf(row.name) }}</span></Label>
              <div v-if="locked(row)" :id="`attr-${i}`" class="flex h-9 items-center"><AttributeValue :value="row.value" :def="attrs.byName(row.name)" /></div>
              <Select v-else-if="typeOf(row.name) === 'bool'" v-model="row.value" :disabled="removed.has(row.name)">
                <SelectTrigger :id="`attr-${i}`" :aria-label="`Value of ${row.name}`"><SelectValue /></SelectTrigger>
                <SelectContent><SelectItem value="true">true</SelectItem><SelectItem value="false">false</SelectItem></SelectContent>
              </Select>
              <Input v-else :id="`attr-${i}`" v-model="row.value" :aria-label="`Value of ${row.name}`" :disabled="removed.has(row.name)" :aria-invalid="touched && !!rowError(row)" :aria-describedby="touched && rowError(row) ? `attr-error-${i}` : undefined" :placeholder="typeOf(row.name) === 'time' ? '2026-12-01T09:30' : ''" />
            </div>
            <Button type="button" variant="ghost" size="icon-sm" :aria-pressed="removed.has(row.name)" :aria-label="row.fresh ? `Discard new row ${i + 1}` : removed.has(row.name) ? `Keep ${row.name}` : `Remove ${row.name}`" :title="row.fresh ? 'Discard' : removed.has(row.name) ? 'Keep' : 'Remove'" @click="row.fresh ? (rows = rows.filter((_, j) => j !== i)) : toggleRemove(row.name)"><Trash2 /></Button>
          </div>
          <p v-if="touched && rowError(row)" :id="`attr-error-${i}`" class="text-xs text-danger" role="alert">{{ rowError(row) }}</p>
        </div>
        <p v-if="rows.length === 0" class="text-sm text-muted-foreground">No editable attributes yet.</p>
        <p v-if="tooMany" class="text-xs text-danger" role="alert">A run holds at most {{ attrs.limits.max_per_workflow }} attributes.</p>
        <div><Button type="button" variant="outline" size="sm" :disabled="unusedNames.length === 0" @click="addRow"><PlusCircle /> Add attribute</Button></div>
        <DialogFooter><Button type="submit" :disabled="busy || (touched && (invalid || nothingToSave))">Save</Button></DialogFooter>
      </form>
    </DialogContent>
  </Dialog>

  <Dialog v-model:open="registering">
    <DialogContent>
      <DialogHeader><DialogTitle>Register a search attribute</DialogTitle><DialogDescription>Makes the name available to every process. The type is final and a name cannot be removed (at most {{ attrs.limits.max_registered }}).</DialogDescription></DialogHeader>
      <form class="grid gap-4" @submit.prevent="register">
        <div class="grid gap-1.5">
          <Label for="new-attr-name">Name</Label>
          <Input id="new-attr-name" v-model="newName" placeholder="customer_tier" autocomplete="off" :aria-invalid="!!nameProblem" :aria-describedby="nameProblem ? 'new-attr-error' : undefined" />
          <p v-if="nameProblem" id="new-attr-error" class="text-xs text-danger" role="alert">{{ nameProblem }}</p>
        </div>
        <div class="grid gap-1.5">
          <Label for="new-attr-type">Type</Label>
          <Select v-model="newType">
            <SelectTrigger id="new-attr-type"><SelectValue /></SelectTrigger>
            <SelectContent><SelectItem v-for="t in ATTRIBUTE_TYPES" :key="t" :value="t">{{ t }}</SelectItem></SelectContent>
          </Select>
        </div>
        <DialogFooter><Button type="submit" :disabled="busy || !newName || !!nameProblem">Register</Button></DialogFooter>
      </form>
    </DialogContent>
  </Dialog>
</template>
