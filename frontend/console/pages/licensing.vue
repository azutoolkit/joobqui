<script setup lang="ts">
import { useLicensing } from '../composables/useLicensing'
const licensing = useLicensing()
useHead({ title: 'Self-hosted licenses · JoobQUI' })
// Where "Contact sales" points (NUXT_PUBLIC_SALES_URL).
const salesUrl = String(useRuntimeConfig().public.salesUrl || 'mailto:sales@joobq.io')
</script>
<template><LicensingPanel :data="licensing.data.value" :credential="licensing.credential.value" :error="licensing.error.value" :pending="licensing.pending.value" :notice="licensing.notice.value" :confirming="licensing.confirming.value" :preferred-plan="licensing.preferredPlan.value" :sales-url="salesUrl" :can-admin="licensing.canAdmin.value" :demo="licensing.scope.demo.value" @refresh="licensing.refresh" @checkout="licensing.command('checkout', $event)" @portal="licensing.command('portal')" @register="(origin: string, name: string) => licensing.command('register', origin, name)" @rotate="licensing.command('rotate', $event)" @disable="licensing.command('disable', $event)" @copy="licensing.copy" :pro-key="licensing.proKey.value" @mint-pro-key="(type: string) => licensing.command('pro-key', type)" @copy-pro-key="licensing.copyProKey" /></template>
