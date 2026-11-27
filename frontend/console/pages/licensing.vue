<script setup lang="ts">
import { useLicensing } from '../composables/useLicensing'
const licensing = useLicensing()
useHead({ title: 'Self-hosted licenses · JoobQUI' })
// Where "Contact sales" points (NUXT_PUBLIC_SALES_URL).
const salesUrl = String(useRuntimeConfig().public.salesUrl || 'mailto:sales@joobq.io')
</script>
<template><LicensingPanel :data="licensing.data.value" :error="licensing.error.value" :pending="licensing.pending.value" :redirecting="licensing.redirecting.value" :notice="licensing.notice.value" :confirming="licensing.confirming.value" :preferred-plan="licensing.preferredPlan.value" :preferred-billing="licensing.preferredBilling.value" :sales-url="salesUrl" :can-admin="licensing.canAdmin.value" :demo="licensing.scope.demo.value" @refresh="licensing.refresh" @checkout="licensing.command('checkout', $event)" @portal="licensing.command('portal')" @disable="licensing.command('disable', $event)" :pro-key="licensing.proKey.value" @mint-pro-key="licensing.command('pro-key')" @copy-pro-key="licensing.copyProKey" :tokens="licensing.tokens.value" :created-token="licensing.createdToken.value" @create-token="licensing.createToken" @revoke-token="licensing.revokeToken" @copy-token="licensing.copyToken" /></template>
