<script setup lang="ts">
import { Plus, X } from 'lucide-vue-next'
import type { AttributeCondition, AttributeDef } from '~/types/workflowFeatures'
import { emptyCondition, OP_LABEL, opsFor, validateCondition } from '~/utils/searchFilters'

/**
 * Builds the conditions of an attribute search. The operators and the value input follow the attribute's type (keyword: equals or
 * starts with; int, float, time: equals or between; bool: equals). Nothing is sent until "Apply".
 */
const props = defineProps<{ catalog: AttributeDef[]; applied: AttributeCondition[]; maxConditions: number }>()
const emit = defineEmits<{ apply: [conditions: AttributeCondition[]] }>()

const rows = ref<AttributeCondition[]>(props.applied.map((c) => ({ ...c })))
// A change from outside (the URL, a chip removed, Clear) replaces the draft.
watch(() => props.applied, (next) => (rows.value = next.map((c) => ({ ...c }))), { deep: true })

const def = (name: string) => props.catalog.find((d) => d.name === name)
const problems = computed(() => rows.value.map((r) => validateCondition(r, def(r.name))))
const canApply = computed(() => problems.value.every((p) => p === null))
const touched = ref(false)

function add() {
  const first = props.catalog[0]
  rows.value = [...rows.value, emptyCondition(first?.name ?? '', 'eq')]
}
function remove(i: number) {
  rows.value = rows.value.filter((_, j) => j !== i)
  touched.value = false
  if (rows.value.every((r) => validateCondition(r, def(r.name)) === null)) emit('apply', rows.value.map((c) => ({ ...c })))
}
function chooseName(i: number, name: string) {
  const type = def(name)?.type
  const row = rows.value[i]!
  rows.value[i] = { ...emptyCondition(name, type && opsFor(type).includes(row.op) ? row.op : 'eq') }
}
function chooseOp(i: number, op: AttributeCondition['op']) {
  rows.value[i] = { ...rows.value[i]!, op, value: '', from: '', to: '' }
}
function apply() {
  touched.value = true
  if (canApply.value) emit('apply', rows.value.map((c) => ({ ...c })))
}
function clear() {
  rows.value = []
  touched.value = false
  emit('apply', [])
}
const placeholder = (d: AttributeDef | undefined) => (d?.type === 'time' ? '2026-12-01 or 2026-12-01T09:30' : d?.type === 'keyword' ? 'text' : d?.type === 'bool' ? '' : 'number')
</script>

<template>
  <section class="space-y-3 rounded-xl border p-3" aria-label="Search attribute filters" data-testid="attribute-filters">
    <p v-if="catalog.length === 0" class="text-sm text-muted-foreground">No searchable attributes are registered. An admin can register one from a workflow’s attributes.</p>
    <div v-for="(row, i) in rows" :key="i" class="grid gap-2 sm:grid-cols-[11rem_9rem_minmax(0,1fr)_auto] sm:items-start" role="group" :aria-label="`Condition ${i + 1}`">
      <Select :model-value="row.name" @update:model-value="(v) => chooseName(i, String(v))">
        <SelectTrigger :aria-label="`Attribute of condition ${i + 1}`"><SelectValue placeholder="Attribute" /></SelectTrigger>
        <SelectContent>
          <SelectItem v-for="d in catalog" :key="d.name" :value="d.name">{{ d.name }} <span class="text-xs text-muted-foreground">{{ d.type }}</span></SelectItem>
        </SelectContent>
      </Select>
      <Select :model-value="row.op" @update:model-value="(v) => chooseOp(i, v as AttributeCondition['op'])">
        <SelectTrigger :aria-label="`Operator of condition ${i + 1}`"><SelectValue /></SelectTrigger>
        <SelectContent>
          <SelectItem v-for="op in opsFor(def(row.name)?.type ?? 'keyword')" :key="op" :value="op">{{ OP_LABEL[op] }}</SelectItem>
        </SelectContent>
      </Select>
      <div class="min-w-0">
        <div v-if="row.op === 'range'" class="grid grid-cols-2 gap-2">
          <Input v-model="row.from" :placeholder="`from ${placeholder(def(row.name))}`" :aria-label="`Lower end of condition ${i + 1}`" :aria-invalid="touched && !!problems[i]" />
          <Input v-model="row.to" :placeholder="`to ${placeholder(def(row.name))}`" :aria-label="`Upper end of condition ${i + 1}`" :aria-invalid="touched && !!problems[i]" />
        </div>
        <Select v-else-if="def(row.name)?.type === 'bool'" :model-value="row.value || undefined" @update:model-value="(v) => (row.value = String(v))">
          <SelectTrigger :aria-label="`Value of condition ${i + 1}`"><SelectValue placeholder="true or false" /></SelectTrigger>
          <SelectContent><SelectItem value="true">true</SelectItem><SelectItem value="false">false</SelectItem></SelectContent>
        </Select>
        <Input v-else v-model="row.value" :placeholder="placeholder(def(row.name))" :aria-label="`Value of condition ${i + 1}`" :aria-invalid="touched && !!problems[i]" :aria-describedby="touched && problems[i] ? `cond-error-${i}` : undefined" @keydown.enter.prevent="apply" />
        <p v-if="touched && problems[i]" :id="`cond-error-${i}`" class="mt-1 text-xs text-danger" role="alert">{{ problems[i] }}</p>
      </div>
      <Button variant="ghost" size="icon-sm" :aria-label="`Remove condition ${i + 1}`" @click="remove(i)"><X /></Button>
    </div>
    <div class="flex flex-wrap items-center gap-2">
      <Button variant="outline" size="sm" :disabled="catalog.length === 0 || rows.length >= maxConditions" @click="add"><Plus /> Add condition</Button>
      <Button size="sm" :disabled="rows.length === 0" @click="apply">Apply</Button>
      <Button variant="ghost" size="sm" :disabled="rows.length === 0 && applied.length === 0" @click="clear">Clear</Button>
      <span class="text-xs text-muted-foreground">All conditions must hold · at most {{ maxConditions }}. Times are read as UTC unless they carry an offset.</span>
    </div>
  </section>
</template>
