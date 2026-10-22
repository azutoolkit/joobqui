<script setup lang="ts">
import type { StepView, WorkflowDetail } from '~/types/workflow'

const props = defineProps<{ workflow: WorkflowDetail; step: StepView | null }>()
const sections = computed(() => {
  const w = props.workflow
  const list: { id: string; title: string; value: unknown; tone?: 'danger' }[] = [{ id: 'input', title: 'Workflow input', value: w.input }]
  if (w.output != null) list.push({ id: 'output', title: 'Workflow output', value: w.output })
  if (w.failure) list.push({ id: 'failure', title: 'Failure', value: w.failure, tone: 'danger' })
  const s = props.step
  if (s) {
    if (s.input != null) list.push({ id: 'step-input', title: `${s.id} input`, value: s.input })
    if (s.output != null) list.push({ id: 'step-output', title: `${s.id} output`, value: s.output })
    if (s.error) list.push({ id: 'step-error', title: `${s.id} error (attempt ${s.attempt})`, value: s.error, tone: 'danger' })
  }
  return list
})
</script>

<template>
  <div class="grid gap-4 lg:grid-cols-2" data-testid="payloads">
    <Card v-for="s in sections" :key="s.id" :data-testid="`payload-${s.id}`">
      <CardHeader><CardTitle :class="s.tone === 'danger' && 'text-danger'">{{ s.title }}</CardTitle></CardHeader>
      <CardContent><JsonViewer :value="s.value" /></CardContent>
    </Card>
    <p v-if="!step" class="text-sm text-muted-foreground lg:col-span-2">Select a step in the graph or timeline to inspect its input, output and error as well.</p>
  </div>
</template>
