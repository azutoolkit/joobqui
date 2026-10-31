<script setup lang="ts">
import { useEnvironment } from '../composables/useEnvironment'
const scope = useEnvironment()
</script>
<template><AccountMfa v-if="scope.capabilities.value.mfa && !scope.demo.value" class="mb-6" /><OAuthClients v-if="scope.capabilities.value.mfa && scope.identity.value?.role === 'admin' && !scope.demo.value" /><TenantManagementPage v-else-if="!scope.capabilities.value.mfa || scope.demo.value" resource="security" /></template>
