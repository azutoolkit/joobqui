<script setup lang="ts">
import { Cpu, Layers, Users } from 'lucide-vue-next'
import type { WorkerNode } from '~/types/worker'
import { formatBytes, formatDuration, formatRelative } from '~/utils/format'
import { resolveWorkerService, resolveWorkerTeam } from '~/composables/useNamespaceFilter'

const props = defineProps<{ worker: WorkerNode; stale: boolean; now: number }>()
const ns = useNamespaceFilter()
const teamName = computed(() => resolveWorkerTeam(props.worker))
const serviceName = computed(() => resolveWorkerService(props.worker))
const FIBER_CELLS = 24
// Each cell stands for an equal share of the worker's capacity.
const lit = computed(() => Math.round((props.worker.fibers_active / Math.max(props.worker.concurrency, 1)) * FIBER_CELLS))
</script>

<template>
  <Card :data-testid="`worker-${worker.id}`" :class="[stale && 'border-danger/50', ns.selectedWorker.value === worker.id && 'border-foreground/50']">
    <CardHeader class="flex-row items-start justify-between gap-2 space-y-0">
      <div class="min-w-0">
        <div class="flex flex-wrap items-center gap-1.5">
          <CardTitle class="truncate font-mono">{{ worker.host }}</CardTitle>
          <Badge variant="outline" class="font-mono text-[10px] uppercase">{{ worker.sdk_language || 'crystal' }}</Badge>
          <Badge v-if="worker.delivery_mode === 'push'" variant="muted" class="font-mono text-[10px]">push</Badge>
        </div>
        <div class="mt-1.5 flex flex-wrap items-center gap-1.5">
          <button
            type="button"
            class="inline-flex items-center gap-1 rounded-md border border-border bg-muted/50 px-1.5 py-0.5 font-mono text-[11px] font-medium text-foreground transition-colors hover:bg-muted"
            :title="`Filter by team: ${teamName}`"
            @click="ns.setTeam(ns.selectedTeam.value === teamName ? null : teamName)"
          >
            <Users class="size-3" /> {{ teamName }}
          </button>
          <button
            type="button"
            class="inline-flex items-center gap-1 rounded-md border px-1.5 py-0.5 font-mono text-[11px] font-medium transition-colors"
            :class="ns.selectedWorker.value === worker.id ? 'border-primary/50 bg-primary/10 text-foreground' : 'border-border bg-muted/50 text-foreground hover:bg-muted'"
            :title="`Filter all screens by worker: ${worker.id}`"
            @click="ns.setWorker(ns.selectedWorker.value === worker.id ? null : worker.id)"
          >
            <Cpu class="size-3" /> {{ worker.id }}
          </button>
          <button
            type="button"
            class="inline-flex items-center gap-1 rounded-md border border-border bg-muted/50 px-1.5 py-0.5 font-mono text-[11px] font-medium text-foreground transition-colors hover:bg-muted"
            :title="`Filter by service namespace: ${serviceName}`"
            @click="ns.setService(ns.selectedService.value === serviceName ? null : serviceName)"
          >
            <Layers class="size-3 text-muted-foreground" /> {{ serviceName }}
          </button>
        </div>
        <CardDescription class="mt-1">
          pid {{ worker.pid }} · {{ (worker.sdk_version || worker.version) ? 'v' + (worker.sdk_version || worker.version) : 'version unknown' }} · up {{ formatDuration(now - worker.started_at) }}<span v-if="worker.poll_latency_ms != null"> · {{ worker.poll_latency_ms.toFixed(1) }} ms poll</span>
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
