<script setup lang="ts">
import { useWorkflows } from '../composables/useWorkflows'
const workflows = useWorkflows()
useHead({ title: 'Workflows · JoobQUI' })
</script>
<template>
  <div class="space-y-5"><div class="inline-flex gap-1 rounded-xl border border-base-300 bg-base-100/80 p-1 backdrop-blur-md" role="group" aria-label="Workflow views"><button class="btn btn-sm border-0 text-xs shadow-none" :class="workflows.view.value === 'executions' ? 'bg-primary/10 text-primary' : 'btn-ghost console-muted'" :aria-pressed="workflows.view.value === 'executions'" @click="workflows.view.value = 'executions'">Execution list</button><button class="btn btn-sm border-0 text-xs shadow-none" :class="workflows.view.value === 'graph' ? 'bg-primary/10 text-primary' : 'btn-ghost console-muted'" :aria-pressed="workflows.view.value === 'graph'" @click="workflows.view.value = 'graph'">Dependency explorer</button></div>
    <EnvironmentOperations v-if="workflows.view.value === 'executions'" resource="workflows" />
    <WorkflowExplorer v-else :key="workflows.scopeKey.value" :workflow="workflows.workflow.value" :graph="workflows.graph.value" :selected-node="workflows.selectedNode.value" :demo="workflows.demo.value" :copy-status="workflows.clipboard.status.value" :copy-error="workflows.clipboard.error.value" @select="workflows.inspect" @copy="workflows.clipboard.copy($event, workflows.selectedNode.value ?? '')" @executions="workflows.view.value = 'executions'" @demo="navigateTo({ path: '/workflows', query: { demo: '1' } })" />
  </div>
</template>
