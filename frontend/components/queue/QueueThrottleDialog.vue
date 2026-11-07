<script setup lang="ts">
import type { Throttle } from '~/types/queue'
import { THROTTLE_LIMITS, THROTTLE_PERIODS, throttleProblem } from '~/utils/throttle'

const props = defineProps<{ queue: string; throttle: Throttle | null }>()
const open = defineModel<boolean>('open', { required: true })
const emit = defineEmits<{ save: [limit: number, periodMs: number]; remove: [] }>()

const CUSTOM = 'custom'
const limit = ref('')
const period = ref<string>(String(THROTTLE_PERIODS[1].ms))
const customMs = ref('')

// Each opening starts from what the queue has now (a realtime event may have changed it meanwhile).
watch(open, (isOpen) => {
  if (!isOpen) return
  const t = props.throttle
  limit.value = t ? String(t.limit) : '10'
  const named = t ? THROTTLE_PERIODS.find((p) => p.ms === t.period_ms) : THROTTLE_PERIODS[1]
  period.value = named ? String(named.ms) : CUSTOM
  customMs.value = t && !named ? String(t.period_ms) : ''
}, { immediate: true })

const periodMs = computed(() => Number(period.value === CUSTOM ? customMs.value.trim() : period.value))
const limitValue = computed(() => Number(limit.value.trim()))
const problem = computed(() => (limit.value.trim() === '' || (period.value === CUSTOM && customMs.value.trim() === '') ? 'Enter a limit and a period.' : throttleProblem(limitValue.value, periodMs.value)))

function save() {
  if (problem.value) return
  emit('save', limitValue.value, periodMs.value)
  open.value = false
}

function remove() {
  emit('remove')
  open.value = false
}
</script>

<template>
  <Dialog v-model:open="open">
    <DialogContent>
      <DialogHeader>
        <DialogTitle>Throttle {{ queue }}</DialogTitle>
        <DialogDescription>
          At most this many tasks of the queue are handed out per period, across every instance. It applies to SDK workers: the SDK gateway
          enforces it when they poll, and a throttled queue gives at most one task per poll. Crystal workers follow only their JoobQ configuration.
        </DialogDescription>
      </DialogHeader>
      <form class="flex flex-wrap items-end gap-3" @submit.prevent="save">
        <div class="space-y-1.5">
          <Label :for="`throttle-limit-${queue}`">Limit</Label>
          <Input :id="`throttle-limit-${queue}`" v-model="limit" class="w-28" inputmode="numeric" autocomplete="off" :placeholder="`${THROTTLE_LIMITS[0]} to ${THROTTLE_LIMITS[1]}`" :aria-invalid="problem !== null" />
        </div>
        <div class="space-y-1.5">
          <Label :for="`throttle-period-${queue}`">Period</Label>
          <Select v-model="period">
            <SelectTrigger :id="`throttle-period-${queue}`" class="w-36"><SelectValue /></SelectTrigger>
            <SelectContent>
              <SelectItem v-for="p in THROTTLE_PERIODS" :key="p.ms" :value="String(p.ms)">{{ p.label }}</SelectItem>
              <SelectItem :value="CUSTOM">milliseconds…</SelectItem>
            </SelectContent>
          </Select>
        </div>
        <div v-if="period === CUSTOM" class="space-y-1.5">
          <Label :for="`throttle-ms-${queue}`">Period (ms)</Label>
          <Input :id="`throttle-ms-${queue}`" v-model="customMs" class="w-32" inputmode="numeric" autocomplete="off" placeholder="1000 to 86400000" :aria-invalid="problem !== null" />
        </div>
        <button type="submit" class="hidden" aria-hidden="true" tabindex="-1" />
      </form>
      <p v-if="problem" class="text-xs text-danger" role="status">{{ problem }}</p>
      <DialogFooter class="gap-2 sm:justify-between">
        <Button v-if="throttle" variant="ghost" class="text-danger hover:text-danger" @click="remove">Remove throttle</Button>
        <span v-else />
        <div class="flex gap-2">
          <Button variant="outline" @click="open = false">Cancel</Button>
          <Button :disabled="problem !== null" @click="save">Save throttle</Button>
        </div>
      </DialogFooter>
    </DialogContent>
  </Dialog>
</template>
