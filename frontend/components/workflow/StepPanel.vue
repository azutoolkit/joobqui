<script setup lang="ts">
import { RotateCcw } from 'lucide-vue-next'
import type { StepView } from '~/types/workflow'
import { formatDateTime } from '~/utils/format'

const props = defineProps<{ step: StepView; canRetry: boolean; busy?: boolean }>()
const emit = defineEmits<{ retry: [] }>()
const { canOperate, operatorTitle } = useRole()
const retryable = computed(() => props.canRetry && props.step.status === 'failed' && props.step.kind === 'activity')
</script>

<template>
  <Card>
    <CardHeader class="flex-row items-start justify-between gap-2 space-y-0">
      <div class="min-w-0">
        <CardTitle class="truncate font-mono">{{ step.id }}</CardTitle>
        <CardDescription>{{ step.activity ?? step.signal ?? step.kind }} · attempt {{ step.attempt }}/{{ step.max_attempts }}</CardDescription>
      </div>
      <div class="flex items-center gap-2">
        <StatusBadge :status="step.compensated ? 'compensated' : step.status" />
        <Button v-if="retryable" size="sm" variant="outline" :disabled="busy || !canOperate" :title="operatorTitle" @click="emit('retry')"><RotateCcw /> Retry step</Button>
      </div>
    </CardHeader>
    <CardContent class="space-y-3 text-sm">
      <dl class="grid grid-cols-2 gap-2 text-xs text-muted-foreground">
        <div><dt>Started</dt><dd class="text-foreground">{{ step.started_at ? formatDateTime(step.started_at) : '—' }}</dd></div>
        <div><dt>Closed</dt><dd class="text-foreground">{{ step.closed_at ? formatDateTime(step.closed_at) : '—' }}</dd></div>
        <div v-if="step.scope"><dt>Cancellation scope</dt><dd class="text-foreground" data-testid="step-panel-scope">{{ step.scope }}</dd></div>
        <div v-if="step.status === 'cancelled'" class="col-span-2"><dd class="text-foreground">Cancelled with its scope before it finished; it has no output.</dd></div>
      </dl>
      <div v-if="step.error" class="rounded-lg border border-danger/40 bg-danger/10 p-3" role="alert">
        <p class="font-medium text-danger">{{ step.error.type }}<span v-if="!step.error.retryable" class="ml-2 text-xs">(not retryable)</span></p>
        <p class="mt-1 break-words text-xs">{{ step.error.message }}</p>
      </div>
      <div v-if="step.input != null"><p class="mb-1 text-xs font-medium text-muted-foreground">Input</p><JsonViewer :value="step.input" max-height="10rem" /></div>
      <div v-if="step.output != null"><p class="mb-1 text-xs font-medium text-muted-foreground">Output</p><JsonViewer :value="step.output" max-height="10rem" /></div>
    </CardContent>
  </Card>
</template>
