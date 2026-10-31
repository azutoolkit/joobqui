<script setup lang="ts">
import { useOperations } from '../composables/useOperations'
import type { OperationResource } from '../types/operations'
import { operationLabels } from '../types/operations'
const props = defineProps<{ resource: OperationResource }>()
const ops = useOperations(props.resource)
useHead({ title: `${operationLabels[props.resource]} · JoobQUI` })
</script>
<template><OperationsGrid :resource="resource" :data="ops.data.value" :loading="ops.loading.value" :error="ops.error.value" :action-error="ops.actionError.value" :notice="ops.notice.value" :environment="ops.selected.value?.name ?? ''" :has-environments="!!ops.scope.environments.value.length" :can-operate="ops.canOperate.value" :demo="ops.scope.demo.value" :busy="ops.busy.value" :expanded="ops.expanded.value" :detail="ops.detail.value" :offset="ops.offset.value" :queue="ops.queue.value" :state="ops.state.value" :queues="ops.queues.value" @refresh="ops.refresh" @page="ops.page" @filter="ops.filter" @action="ops.act" @inspect="ops.inspect" @connect="navigateTo('/connect')" /><JobSubmission v-if="resource === 'jobs' && ops.canOperate.value && ops.selected.value" :busy="ops.submitting.value" :reset="`${ops.scope.organization.value}:${ops.scope.environment.value}`" @submit="ops.enqueue" /></template>
