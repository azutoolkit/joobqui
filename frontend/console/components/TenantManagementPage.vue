<script setup lang="ts">
import { useTenantManagement } from '../composables/useTenantManagement'
import type { ManagementResource } from '../types/management'
import { managementLabels } from '../types/management'
const props = defineProps<{ resource: ManagementResource }>()
const page = useTenantManagement(props.resource)
useHead({ title: `${managementLabels[props.resource]} · JoobQUI` })
</script>
<template><TenantManagementView :invitations="page.invitations.value" @revoke-invitation="page.revokeInvitation" :resource="resource" :data="page.data.value" :loading="page.loading.value" :busy="page.busy.value" :error="page.error.value" :notice="page.notice.value" :secret="page.secret.value" :offset="page.offset.value" :admin="page.admin.value" :restricted="page.restricted.value" :demo="page.scope.demo.value" :account-id="page.scope.identity.value?.account_id ?? 0" :scope-key="page.scope.organization.value" @refresh="page.refresh" @page="page.page" @action="page.act" @copy="page.copy" @dismiss-secret="page.secret.value = ''" /></template>
