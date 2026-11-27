<script setup lang="ts">
import { AlertCircle, Ban, ArrowRightCircle, CheckCircle2, Circle, Clock, Loader2, PauseCircle, RotateCcw, SkipForward, Undo2, XCircle } from 'lucide-vue-next'
import type { Component } from 'vue'
import { titleCase } from '~/utils/format'

type Variant = 'success' | 'warning' | 'danger' | 'active' | 'compensated' | 'muted'

const props = defineProps<{ status: string; /** Overrides the colour, e.g. the graph shows a compensated step in red. */ tone?: Variant }>()

// Colour never carries the meaning alone: every status also has an icon and a word.
interface View { variant: Variant; icon: Component; spin?: boolean }
const MAP: Record<string, View> = {
  running: { variant: 'active', icon: Loader2, spin: true },
  scheduled: { variant: 'active', icon: Clock },
  waiting: { variant: 'warning', icon: PauseCircle },
  retry_wait: { variant: 'warning', icon: RotateCcw },
  retrying: { variant: 'warning', icon: RotateCcw },
  completed: { variant: 'success', icon: CheckCircle2 },
  failed: { variant: 'danger', icon: XCircle },
  timed_out: { variant: 'danger', icon: AlertCircle },
  continued_as_new: { variant: 'compensated', icon: ArrowRightCircle },
  accepted: { variant: 'active', icon: Loader2, spin: true },
  rejected: { variant: 'warning', icon: Ban },
  terminated: { variant: 'danger', icon: Ban },
  cancelled: { variant: 'muted', icon: Ban },
  compensated: { variant: 'compensated', icon: Undo2 },
  skipped: { variant: 'muted', icon: SkipForward },
  pending: { variant: 'muted', icon: Circle },
  paused: { variant: 'warning', icon: PauseCircle },
}
const view = computed<View>(() => MAP[props.status] ?? { variant: 'muted', icon: Circle })
</script>

<template>
  <Badge :variant="tone ?? view.variant">
    <component :is="view.icon" :class="{ 'animate-spin motion-reduce:animate-none': view.spin }" aria-hidden="true" />
    {{ titleCase(status) }}
  </Badge>
</template>
