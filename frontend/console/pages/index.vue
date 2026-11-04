<script setup lang="ts">
import { useConsoleAction } from '../composables/useConsoleActions'
import { useFleetTelemetry } from '../composables/useFleetTelemetry'
import { useEnvironment } from '../composables/useEnvironment'
import type { MetricModel } from '../types/presentation'
const scope = useEnvironment()
const telemetry = useFleetTelemetry()
useConsoleAction({ id: 'refresh-fleet', title: 'Refresh fleet telemetry', detail: 'Read current observations for this workspace and environment', run: refresh })
const metrics = computed<MetricModel[]>(() => [
  { key: 'processed', label: 'Processed jobs', value: telemetry.totals.value.reporting ? telemetry.totals.value.processed : null, description: 'Cumulative engine counter', tone: 'primary', series: telemetry.histories.value.processed ?? [] },
  { key: 'completed', label: 'Completed jobs', value: telemetry.totals.value.reporting ? telemetry.totals.value.completed : null, description: 'Across reporting environments', tone: 'success', series: telemetry.histories.value.completed ?? [] },
  { key: 'retries', label: 'Retry attempts', value: telemetry.totals.value.reporting ? telemetry.totals.value.retries : null, description: 'Retries recorded by the engine', tone: 'warning', series: telemetry.histories.value.retries ?? [] },
  { key: 'dead', label: 'Dead letters', value: telemetry.totals.value.reporting ? telemetry.totals.value.dead : null, description: telemetry.totals.value.dead ? 'Requires operator review' : 'No dead letters in this scope', tone: telemetry.totals.value.dead ? 'error' : 'success', series: telemetry.histories.value.dead ?? [] },
])
async function refresh() { if (scope.error.value) await scope.loadEnvironments(); await telemetry.refresh() }
const connect = () => navigateTo({ path: '/connect', query: scope.demo.value ? { demo: '1' } : {} })
useHead({ title: 'Fleet overview · JoobQUI' })
</script>
<template><FleetDashboard :fleet="telemetry.fleet.value" :loading="telemetry.loading.value" :error="telemetry.error.value || scope.error.value" :totals="telemetry.totals.value" :points="telemetry.points.value" :metrics="metrics" :now="telemetry.now.value" :demo="scope.demo.value" :self-hosted="scope.selfHosted.value" :offset="scope.offset.value" :next="scope.nextOffset.value" :can-connect="scope.identity.value?.role === 'admin' && !scope.selfHosted.value" @refresh="refresh" @page="scope.page" @connect="connect" /></template>
