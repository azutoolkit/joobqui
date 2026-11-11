<script setup lang="ts">
import { TriangleAlert } from 'lucide-vue-next'

const { plan, lapsed } = useEntitlements()
</script>

<template>
  <div v-if="lapsed" class="flex items-center justify-center gap-2 border-b border-warning/30 bg-card px-4 py-1.5 text-xs text-foreground" role="status" data-testid="plan-banner">
    <TriangleAlert class="size-3.5 text-warning" aria-hidden="true" />
    <span>
      The licence is {{ plan?.status === 'unreachable' ? 'not renewing' : 'expired' }}: this server is running at Community until it checks in again. Your queues and workers keep running.
    </span>
  </div>
</template>
