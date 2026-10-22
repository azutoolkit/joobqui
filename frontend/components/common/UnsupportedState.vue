<script setup lang="ts">
import { PlugZap } from 'lucide-vue-next'

defineProps<{ feature: string }>()
</script>

<template>
  <EmptyState :icon="PlugZap" title="Not available on this server" :description="`This page needs ${feature}, which the connected backend does not report. Upgrade joobqui or switch the console to mock mode.`" />
</template>
