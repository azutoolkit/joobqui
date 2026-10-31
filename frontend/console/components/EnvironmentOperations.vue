<script setup lang="ts">
import { useOperations } from '../composables/useOperations'
import { useConsoleAction } from '../composables/useConsoleActions'
import type { OperationResource } from '../types/operations'
import { operationLabels } from '../types/operations'
const props = defineProps<{ resource: OperationResource }>()
const ops = useOperations(props.resource)
const canMutateSelection = computed(() => ops.canOperate.value && !!ops.selectedRow.value && !ops.busy.value && !ops.loading.value && !ops.uncertain.value && (['queues', 'dlq'].includes(props.resource) || props.resource === 'schedules' && ops.data.value?.schedule_controls === true))
useConsoleAction({ id: `refresh-${props.resource}`, title: `Refresh ${operationLabels[props.resource].toLowerCase()}`, detail: 'Read current state from the selected environment', run: ops.refresh })
useConsoleAction({ id: `operate-${props.resource}`, get title() { const row = ops.selectedRow.value; return props.resource === 'dlq' ? `Redrive job ${row?.id ?? ''}` : `${row?.status === 'paused' ? 'Resume' : 'Pause'} ${props.resource === 'queues' ? 'queue' : 'schedule'} ${row?.name ?? row?.id ?? ''}` }, detail: 'Apply the action to the selected row in this environment', run: async () => { if (ops.selectedRow.value) await ops.act(ops.selectedRow.value) } }, canMutateSelection)
function copy(value: unknown, key: string) { if (!ops.busy.value && !ops.uncertain.value) void ops.clipboard.copy(value, key) }
useHead({ title: `${operationLabels[props.resource]} · JoobQUI` })
</script>
<template>
  <OperationsGrid :resource="resource" :data="ops.data.value" :rows="ops.rows.value" :loading="ops.loading.value" :error="ops.error.value" :action-error="ops.actionError.value" :notice="ops.notice.value" :environment="ops.selected.value?.name ?? ''" :has-environments="!!ops.scope.environments.value.length" :can-operate="ops.canOperate.value" :can-connect="ops.scope.identity.value?.role === 'admin' && !ops.scope.demo.value" :demo="ops.scope.demo.value" :busy="ops.busy.value" :pending-action="ops.pendingAction.value" :uncertain-id="ops.uncertain.value?.row.id ?? ''" :expanded="ops.expanded.value" :detail="ops.detail.value" :detail-loading="ops.detailLoading.value" :detail-error="ops.detailError.value" :offset="ops.offset.value" :queue="ops.queue.value" :state="ops.state.value" :search="ops.search.value" :queues="ops.queues.value" :reset-key="`${ops.scope.organization.value}:${ops.scope.environment.value}:${ops.offset.value}:${ops.queue.value}:${ops.state.value}`" :copy-key="ops.clipboard.key.value" :copy-status="ops.clipboard.status.value" :copy-error="ops.clipboard.error.value" @refresh="ops.refresh" @retry="ops.retry" @page="ops.page" @filter="ops.filter" @search="ops.find" @action="ops.act" @select="ops.select" @inspect="ops.inspect" @copy="copy" @connect="navigateTo('/connect')" />
  <JobSubmission v-if="resource === 'jobs' && ops.canOperate.value && ops.selected.value" :busy="ops.submitting.value" :reset="`${ops.scope.organization.value}:${ops.scope.environment.value}`" @submit="ops.enqueue" />
</template>
