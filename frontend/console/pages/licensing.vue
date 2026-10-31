<script setup lang="ts">
import { useLicensing } from '../composables/useLicensing'
const licensing = useLicensing()
useHead({ title: 'Self-hosted licenses · JoobQUI' })
</script>
<template><LicensingPanel :data="licensing.data.value" :credential="licensing.credential.value" :error="licensing.error.value" :pending="licensing.pending.value" :notice="licensing.notice.value" :can-admin="licensing.canAdmin.value" :demo="licensing.scope.demo.value" @refresh="licensing.refresh" @checkout="licensing.command('checkout')" @portal="licensing.command('portal')" @register="licensing.command('register', $event)" @disable="licensing.command('disable', $event)" @copy="licensing.copy" /></template>
