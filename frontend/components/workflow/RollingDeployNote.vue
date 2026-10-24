<script setup lang="ts">
import { TriangleAlert } from 'lucide-vue-next'
import { ROLLING_DEPLOY_WARNING } from '~/utils/workflowOps'
</script>

<template>
  <div class="flex items-start gap-2 rounded-lg border border-warning/40 bg-warning/10 px-3 py-2 text-sm" role="note" data-testid="rolling-deploy-note">
    <TriangleAlert class="mt-0.5 size-4 shrink-0 text-warning" aria-hidden="true" />
    <div>
      <p class="font-medium">Before the first promote or re-pin: rolling deploys</p>
      <p class="text-muted-foreground">{{ ROLLING_DEPLOY_WARNING }}</p>
    </div>
  </div>
</template>
