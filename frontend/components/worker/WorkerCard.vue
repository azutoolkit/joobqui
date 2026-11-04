<script setup lang="ts">
import type { WorkerNode } from '~/types/worker'
import { formatBytes, formatDuration, formatRelative } from '~/utils/format'

const props = defineProps<{ worker: WorkerNode; stale: boolean; now: number }>()
const FIBER_CELLS = 24
// Each cell stands for an equal share of the worker's capacity.
const lit = computed(() => Math.round((props.worker.fibers_active / Math.max(props.worker.concurrency, 1)) * FIBER_CELLS))
</script>

<template>
  <Card :data-testid="`worker-${worker.id}`" :class="stale && 'border-danger/50'">
    <CardHeader class="flex-row items-start justify-between gap-2 space-y-0">
      <div class="min-w-0">
        <div class="flex items-center gap-2">
          <CardTitle class="truncate font-mono">{{ worker.host }}</CardTitle>
          <Badge variant="outline" class="font-mono text-[10px] uppercase">{{ worker.sdk_language || 'crystal' }}</Badge>
          <Badge v-if="worker.delivery_mode === 'push'" variant="muted" class="font-mono text-[10px]">push</Badge>
        </div>
        <CardDescription>
          <span v-if="worker.service_name" class="font-medium text-foreground">{{ worker.service_name }} · </span>pid {{ worker.pid }} · v{{ worker.sdk_version || worker.version }} · up {{ formatDuration(now - worker.started_at) }}<span v-if="worker.poll_latency_ms != null"> · {{ worker.poll_latency_ms.toFixed(1) }} ms poll</span>
        </CardDescription>
      </div>
      <StatusBadge :status="stale ? 'failed' : 'running'" />
    </CardHeader>
    <CardContent class="space-y-3">
      <p v-if="stale" class="text-xs text-danger" role="alert">No heartbeat for {{ formatDuration(now - worker.last_heartbeat) }}: this node may be down.</p>
      <p v-else class="text-xs text-muted-foreground">Heartbeat {{ formatRelative(worker.last_heartbeat, now) }}</p>

      <div>
        <div class="mb-1 flex justify-between text-xs text-muted-foreground"><span>Fibers</span><span class="tabular-nums">{{ worker.fibers_active }} / {{ worker.concurrency }}</span></div>
        <div class="grid grid-cols-12 gap-1" role="img" :aria-label="`${worker.fibers_active} of ${worker.concurrency} fibers busy`">
          <span v-for="i in FIBER_CELLS" :key="i" class="h-2 rounded-sm transition-colors" :class="i <= lit ? 'bg-active' : 'bg-muted'" />
        </div>
      </div>
      <div class="grid grid-cols-2 gap-3 text-xs">
        <div><div class="mb-1 flex justify-between text-muted-foreground"><span>CPU</span><span class="tabular-nums">{{ worker.cpu_pct.toFixed(0) }}%</span></div><Progress :model-value="Math.min(100, worker.cpu_pct)" aria-label="CPU" /></div>
        <div><div class="mb-1 flex justify-between text-muted-foreground"><span>Memory</span><span class="tabular-nums">{{ formatBytes(worker.rss_kb) }}</span></div><Progress :model-value="Math.min(100, worker.rss_kb / 10485.76)" aria-label="Memory (of 1 GB)" /></div>
      </div>
      <div class="flex flex-wrap gap-1"><Badge v-for="q in worker.queues" :key="q" variant="muted">{{ q }}</Badge></div>
    </CardContent>
  </Card>
</template>
