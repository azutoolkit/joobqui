<script setup lang="ts">
import { Lock, RotateCcw, Zap } from 'lucide-vue-next'
import type { Setting } from '~/types/settings'
import { formatRelative } from '~/utils/format'
import { sourceLabel } from '~/utils/settings'

/** One setting: a control for its type, where its value comes from, and whether it applies live or at a restart. */
const props = defineProps<{ item: Setting; modelValue: string; touched: boolean; error?: string; now: number }>()
const emit = defineEmits<{ 'update:modelValue': [value: string]; reset: [] }>()

const id = computed(() => `setting-${props.item.name}`)
const replacing = ref(false)
const bool = computed(() => (props.modelValue === '' ? (props.item.default ?? 'false') : props.modelValue) === 'true')
const placeholder = computed(() => (props.item.default !== null ? props.item.default : props.item.type === 'list' && props.item.options.length ? props.item.options.join(', ') : ''))
const cleared = computed(() => props.touched && props.modelValue === '' && props.item.set)
watch(() => props.item.set, () => (replacing.value = false))
</script>

<template>
  <div class="grid gap-2 border-b py-4 last:border-b-0 md:grid-cols-[minmax(0,2fr)_minmax(0,3fr)] md:gap-6" :data-testid="`setting-${item.name}`">
    <div class="space-y-1">
      <Label :for="id" class="flex flex-wrap items-center gap-2">
        {{ item.label }}
        <Badge v-if="item.locked" variant="warning"><Lock aria-hidden="true" /> set by environment</Badge>
        <Badge v-else-if="!item.editable" variant="muted">read-only</Badge>
        <Badge v-if="item.apply === 'live' && item.editable" variant="success"><Zap aria-hidden="true" /> live</Badge>
        <Badge v-if="item.pending_restart" variant="warning">restart to apply</Badge>
        <Badge v-if="item.not_applied" variant="danger">saved but not applied</Badge>
      </Label>
      <p class="font-mono text-xs text-muted-foreground">{{ item.name }}</p>
      <p class="text-xs text-muted-foreground">{{ item.help }}</p>
    </div>
    <div class="space-y-1.5">
      <template v-if="!item.editable">
        <p class="rounded-md border bg-muted px-3 py-2 font-mono text-sm" :id="id">{{ item.secret ? (item.set ? '•••••••• (set)' : 'not set') : (item.value ?? item.default ?? 'not set') }}</p>
      </template>
      <template v-else-if="item.type === 'bool'">
        <div class="flex items-center gap-3">
          <Switch :id="id" :model-value="bool" @update:model-value="(v: boolean) => emit('update:modelValue', v ? 'true' : 'false')" />
          <span class="text-sm text-muted-foreground">{{ bool ? 'On' : 'Off' }}</span>
        </div>
      </template>
      <template v-else-if="item.type === 'enum'">
        <Select :model-value="modelValue || item.default || ''" @update:model-value="(v) => emit('update:modelValue', String(v))">
          <SelectTrigger :id="id" class="w-48"><SelectValue /></SelectTrigger>
          <SelectContent><SelectItem v-for="o in item.options" :key="o" :value="o">{{ o }}</SelectItem></SelectContent>
        </Select>
      </template>
      <template v-else-if="item.secret">
        <div v-if="!replacing && !touched" class="flex flex-wrap items-center gap-2">
          <Badge :variant="item.set ? 'success' : 'muted'">{{ item.set ? 'set' : 'not set' }}</Badge>
          <Button size="sm" variant="outline" type="button" @click="replacing = true">{{ item.set ? 'Replace' : 'Set' }}</Button>
        </div>
        <Input v-else :id="id" type="password" autocomplete="new-password" :model-value="modelValue" :placeholder="cleared ? 'cleared: the default applies' : 'new value'" :aria-invalid="!!error"
          @update:model-value="(v) => emit('update:modelValue', String(v))" />
      </template>
      <Input v-else :id="id" :type="item.type === 'int' ? 'number' : 'text'" :min="item.min ?? undefined" :max="item.max ?? undefined"
        :inputmode="item.type === 'int' ? 'numeric' : undefined" :model-value="modelValue" :placeholder="placeholder" :aria-invalid="!!error"
        autocomplete="off" @update:model-value="(v) => emit('update:modelValue', String(v))" />
      <p v-if="error" class="text-xs text-danger" role="alert">{{ item.name }} {{ error }}</p>
      <p v-if="item.not_applied" class="text-xs text-danger">Saved but not applied at this start: {{ item.not_applied }}. Fix it, then restart.</p>
      <div class="flex flex-wrap items-center gap-2 text-xs text-muted-foreground">
        <span>{{ sourceLabel(item) }}</span>
        <span v-if="item.updated_at">· changed {{ formatRelative(item.updated_at, now) }}{{ item.updated_by ? ` by ${item.updated_by}` : '' }}</span>
        <Button v-if="item.editable && (item.set || touched)" size="sm" variant="ghost" type="button" class="h-6 px-2 text-xs" @click="replacing = false; emit('reset')">
          <RotateCcw aria-hidden="true" /> {{ touched ? 'Undo' : 'Use default' }}
        </Button>
      </div>
    </div>
  </div>
</template>
