<script setup lang="ts">
import { Gauge, Layers, Pause, Play, Trash2, Users } from 'lucide-vue-next'
import type { QueueInfo } from '~/types/queue'
import { formatNumber } from '~/utils/format'
import { formatThrottle } from '~/utils/throttle'

const props = defineProps<{ queue: QueueInfo }>()
const emit = defineEmits<{ pause: []; resume: []; clear: []; concurrency: [value: number]; throttle: [limit: number, periodMs: number]; unthrottle: [] }>()
const { supports } = useCapabilities()
const { canOperate, operatorTitle } = useRole()
const ns = useNamespaceFilter()
const ownership = computed(() => ns.queueOwnership.value[props.queue.name])

// The slider shows the pending value while dragging and only commits on release.
const draft = ref(props.queue.concurrency)
watch(() => props.queue.concurrency, (v) => (draft.value = v))
const throttleOpen = ref(false)
const configThrottle = computed(() => props.queue.throttle?.source === 'config')
const throttleHint = computed(() => {
  if (configThrottle.value) return 'Set in the JoobQ configuration; change it there.'
  if (props.queue.throttle) return 'Set from the console; applies to SDK workers.'
  return 'No limit. A throttle set here applies to SDK workers.'
})
const utilisation = computed(() => Math.min(100, (props.queue.processing / Math.max(props.queue.concurrency, 1)) * 100))
</script>

<template>
  <Card :data-testid="`queue-${queue.name}`">
    <CardHeader class="flex-row items-start justify-between gap-2 space-y-0">
      <div class="min-w-0">
        <CardTitle class="truncate text-base"><NuxtLink :to="`/queues/${encodeURIComponent(queue.name)}`" class="underline-offset-2 hover:underline">{{ queue.name }}</NuxtLink></CardTitle>
        <div v-if="ownership" class="mt-1 flex flex-wrap items-center gap-1">
          <button
            v-for="t in ownership.teams"
            :key="t"
            type="button"
            class="inline-flex items-center gap-1 rounded border border-primary/30 bg-primary/10 px-1.5 py-0.5 font-mono text-[10px] font-medium text-primary hover:bg-primary/20"
            @click="ns.setTeam(ns.selectedTeam.value === t ? null : t)"
          >
            <Users class="size-2.5" /> {{ t }}
          </button>
          <button
            v-for="s in ownership.services"
            :key="s"
            type="button"
            class="inline-flex items-center gap-1 rounded border border-border bg-muted/50 px-1.5 py-0.5 font-mono text-[10px] text-muted-foreground hover:bg-muted hover:text-foreground"
            @click="ns.setService(ns.selectedService.value === s ? null : s)"
          >
            <Layers class="size-2.5" /> {{ s }}
          </button>
        </div>
        <CardDescription class="mt-1 tabular-nums">{{ formatNumber(queue.throughput, 1) }} jobs/s</CardDescription>
      </div>
      <StatusBadge :status="queue.paused ? 'paused' : 'running'" />
    </CardHeader>
    <CardContent class="space-y-4">
      <dl class="grid grid-cols-3 gap-2 text-center">
        <div><dd class="font-mono text-lg tabular-nums">{{ queue.size }}</dd><dt class="text-xs text-muted-foreground">waiting</dt></div>
        <div><dd class="font-mono text-lg tabular-nums">{{ queue.processing }}</dd><dt class="text-xs text-muted-foreground">running</dt></div>
        <div><dd class="font-mono text-lg tabular-nums" :class="queue.dead > 0 && 'text-danger'">{{ queue.dead }}</dd><dt class="text-xs text-muted-foreground">dead</dt></div>
      </dl>
      <div class="space-y-1.5">
        <div class="flex justify-between text-xs text-muted-foreground"><span>Utilisation</span><span class="tabular-nums">{{ queue.processing }} / {{ queue.concurrency }}</span></div>
        <Progress :model-value="utilisation" :aria-label="`${queue.name} utilisation`" />
      </div>
      <div v-if="supports('queue_concurrency')" class="space-y-1.5">
        <div class="flex justify-between text-xs text-muted-foreground"><Label :for="`c-${queue.name}`">Concurrency</Label><span class="tabular-nums">{{ draft }}</span></div>
        <Slider :model-value="[draft]" :disabled="!canOperate" :title="operatorTitle" :min="1" :max="100" :step="1" :label="`${queue.name} concurrency`" @update:model-value="(v) => v && (draft = v[0]!)" @value-commit="(v) => v && v[0] !== queue.concurrency && emit('concurrency', v[0]!)" />
      </div>
      <div class="space-y-1" :data-testid="`throttle-${queue.name}`">
        <div class="flex items-center justify-between gap-2 text-xs text-muted-foreground">
          <span class="inline-flex items-center gap-1"><Gauge class="size-3" /> Throttle</span>
          <span class="flex items-center gap-2">
            <span class="font-mono tabular-nums" :class="queue.throttle && 'text-foreground'">{{ queue.throttle ? formatThrottle(queue.throttle) : 'none' }}</span>
            <Button
              v-if="!configThrottle"
              size="sm"
              variant="outline"
              class="h-6 px-2 text-xs"
              :disabled="!canOperate"
              :title="operatorTitle ?? 'At most N tasks per period, handed to SDK workers'"
              :aria-label="`${queue.throttle ? 'Change' : 'Set'} the throttle of ${queue.name}`"
              @click="throttleOpen = true"
            >{{ queue.throttle ? 'Change' : 'Set' }}</Button>
          </span>
        </div>
        <p class="text-[11px] text-muted-foreground">{{ throttleHint }}</p>
      </div>
    </CardContent>
    <CardFooter class="gap-2">
      <Button v-if="supports('queue_pause')" size="sm" variant="outline" :disabled="!canOperate" :title="operatorTitle" @click="queue.paused ? emit('resume') : emit('pause')">
        <component :is="queue.paused ? Play : Pause" /> {{ queue.paused ? 'Resume' : 'Pause' }}
      </Button>
      <AlertDialog>
        <AlertDialogTrigger as-child><Button size="sm" variant="ghost" :disabled="queue.size === 0 || !canOperate" :title="operatorTitle" class="ml-auto text-danger hover:text-danger"><Trash2 /> Clear</Button></AlertDialogTrigger>
        <AlertDialogContent>
          <AlertDialogHeader><AlertDialogTitle>Clear {{ queue.name }}?</AlertDialogTitle><AlertDialogDescription>All {{ queue.size }} waiting jobs are deleted for good. Jobs already running are not affected.</AlertDialogDescription></AlertDialogHeader>
          <AlertDialogFooter><AlertDialogCancel>Keep them</AlertDialogCancel><AlertDialogAction @click="emit('clear')">Clear queue</AlertDialogAction></AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
    </CardFooter>
    <QueueThrottleDialog v-if="!configThrottle" v-model:open="throttleOpen" :queue="queue.name" :throttle="queue.throttle" @save="(limit, ms) => emit('throttle', limit, ms)" @remove="emit('unthrottle')" />
  </Card>
</template>
