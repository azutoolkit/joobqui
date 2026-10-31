<script setup lang="ts">
import { useWorkflows } from '../composables/useWorkflows'
const workflows = useWorkflows()
</script>
<template><EnvironmentOperations resource="workflows" /><div v-if="workflows.demo.value" class="mt-6"><WorkflowExplorer :workflow="workflows.workflow.value" :demo="true" /></div></template>
