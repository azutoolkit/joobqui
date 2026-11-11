<script setup lang="ts">
import { PlugZap } from 'lucide-vue-next'

const props = defineProps<{ feature: string }>()
const { plan } = useEntitlements()
// A licensed server that lacks a feature lacks it because of its plan: say which, instead of blaming the version.
const description = computed(() =>
  plan.value
    ? `${props.feature} is included in the Pro and Enterprise plans. This server is on ${plan.value.tier}. Upgrade at app.joobq.io.`
    : `This page needs ${props.feature}, which the connected backend does not report. Upgrade joobqui or switch the console to mock mode.`,
)
</script>

<template>
  <EmptyState :icon="PlugZap" :title="plan ? 'Not included in your plan' : 'Not available on this server'" :description="description" />
</template>
