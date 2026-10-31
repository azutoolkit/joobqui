<script setup lang="ts">
import { Background } from '@vue-flow/background'
import { Controls } from '@vue-flow/controls'
import { VueFlow, type Edge, type Node } from '@vue-flow/core'
import { MiniMap } from '@vue-flow/minimap'
import '@vue-flow/core/dist/style.css'
import '@vue-flow/core/dist/theme-default.css'
import '@vue-flow/controls/dist/style.css'
import '@vue-flow/minimap/dist/style.css'
import type { StepView } from '~/types/workflow'
import { layoutDag, topologyKey } from '~/utils/dag-layout'

const props = defineProps<{ steps: StepView[]; compensations: StepView[]; selectedId: string | null }>()
const emit = defineEmits<{ select: [id: string] }>()

const all = computed(() => [...props.steps, ...props.compensations.map((c) => ({ ...c, depends_on: [] as string[] }))])
// Layout depends only on topology, so a status change re-colours nodes without moving them.
const layout = shallowRef(layoutDag(props.steps))
watch(() => topologyKey(props.steps), () => (layout.value = layoutDag(props.steps)))
const positions = computed(() => new Map(layout.value.nodes.map((n) => [n.id, n])))

// Vue Flow's zoom buttons are icon-only and unlabeled; name them for assistive technology.
const CONTROL_LABELS: Record<string, string> = { zoomin: 'Zoom in', zoomout: 'Zoom out', fitview: 'Fit graph to view', interactive: 'Lock or unlock the graph' }
const root = ref<HTMLElement | null>(null)
function labelControls() {
  for (const [name, label] of Object.entries(CONTROL_LABELS)) {
    root.value?.querySelector<HTMLElement>(`.vue-flow__controls-${name}`)?.setAttribute('aria-label', label)
  }
}

// The controls render after mount (the graph is client-only), so label them whenever the DOM changes.
let observer: MutationObserver | undefined
onMounted(() => {
  labelControls()
  if (root.value) (observer = new MutationObserver(labelControls)).observe(root.value, { childList: true, subtree: true })
})
onBeforeUnmount(() => observer?.disconnect())

const reduced = usePreferredReducedMotion()
const nodes = computed<Node[]>(() => {
  const lowest = Math.max(0, ...[...positions.value.values()].map((p) => p.y)) + 140
  return all.value.map((step, i) => {
    const p = positions.value.get(step.id) ?? { x: 16 + (i % 4) * 250, y: lowest + Math.floor(i / 4) * 100 }
    return { id: step.id, type: 'step', position: p, data: { step, selected: step.id === props.selectedId }, draggable: false }
  })
})
const edges = computed<Edge[]>(() =>
  layout.value.edges.map((e) => {
    const target = props.steps.find((s) => s.id === e.target)
    return { ...e, animated: reduced.value !== 'reduce' && target?.status === 'running', style: { stroke: 'var(--muted-foreground)', strokeWidth: 1.5 } }
  }),
)
</script>

<template>
  <div ref="root" class="h-[32rem] overflow-hidden rounded-xl border bg-card/40" role="group" aria-label="Workflow graph" data-testid="graph">
    <ClientOnly>
      <VueFlow :nodes="nodes" :edges="edges" :nodes-connectable="false" :min-zoom="0.3" :max-zoom="1.5" fit-view-on-init @node-click="({ node }) => emit('select', node.id)">
        <template #node-step="nodeProps"><StepNode v-bind="nodeProps" /></template>
        <Background pattern-color="var(--ui-border)" :gap="20" />
        <Controls position="bottom-left" />
        <MiniMap pannable zoomable class="!hidden sm:!block" />
      </VueFlow>
      <template #fallback><Skeleton class="size-full" /></template>
    </ClientOnly>
  </div>
</template>
