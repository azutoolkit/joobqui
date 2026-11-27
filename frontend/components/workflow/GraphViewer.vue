<script setup lang="ts">
import { Background } from '@vue-flow/background'
import { Controls } from '@vue-flow/controls'
import { Position, VueFlow, useVueFlow, type Edge, type Node } from '@vue-flow/core'
import { useLocalStorage } from '@vueuse/core'
import { MiniMap } from '@vue-flow/minimap'
import '@vue-flow/core/dist/style.css'
import '@vue-flow/core/dist/theme-default.css'
import '@vue-flow/controls/dist/style.css'
import '@vue-flow/minimap/dist/style.css'
import { ArrowDown, ArrowRight } from 'lucide-vue-next'
import type { StepView } from '~/types/workflow'
import { DEFAULT_GRAPH_DIRECTION, NODE_HEIGHT, NODE_WIDTH, layoutDag, topologyKey, type GraphDirection } from '~/utils/dag-layout'

const props = defineProps<{ steps: StepView[]; compensations: StepView[]; selectedId: string | null }>()
const emit = defineEmits<{ select: [id: string] }>()

const all = computed(() => [...props.steps, ...props.compensations.map((c) => ({ ...c, depends_on: [] as string[] }))])
// Left to right by default; the choice is remembered per browser.
const stored = useLocalStorage<GraphDirection>('joobqui_graph_direction', DEFAULT_GRAPH_DIRECTION)
const direction = computed<GraphDirection>({ get: () => (stored.value === 'TB' ? 'TB' : 'LR'), set: (v) => (stored.value = v) })

// Layout depends only on topology and direction, so a status change re-colours nodes without moving them.
const layout = shallowRef(layoutDag(props.steps, direction.value))
const { fitView } = useVueFlow('workflow-graph')
watch([() => topologyKey(props.steps), direction], async () => {
  layout.value = layoutDag(props.steps, direction.value)
  await nextTick()
  void fitView({ padding: 0.15 })
})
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

const nodes = computed<Node[]>(() => {
  const placed = [...positions.value.values()]
  const vertical = direction.value === 'TB'
  // Compensations have no edges: a column to the right of a vertical graph, a band below a horizontal one.
  const right = Math.max(0, ...placed.map((p) => p.x)) + NODE_WIDTH + 64
  const lowest = Math.max(0, ...placed.map((p) => p.y)) + 140
  let extra = 0
  return all.value.map((step) => {
    const placedAt = positions.value.get(step.id)
    const i = placedAt ? 0 : extra++
    const p = placedAt
      ? { x: placedAt.x, y: placedAt.y }
      : vertical
        ? { x: right, y: 16 + i * (NODE_HEIGHT + 28) }
        : { x: 16 + (i % 4) * 250, y: lowest + Math.floor(i / 4) * 100 }
    return {
      id: step.id,
      type: 'step',
      position: p,
      sourcePosition: vertical ? Position.Bottom : Position.Right,
      targetPosition: vertical ? Position.Top : Position.Left,
      data: { step, selected: step.id === props.selectedId, direction: direction.value },
      draggable: false,
    }
  })
})
const edges = computed<Edge[]>(() =>
  layout.value.edges.map((e) => {
    const target = props.steps.find((s) => s.id === e.target)
    // The edge into a running step is dashed and still: the step's own colour says it is running.
    return { ...e, style: { stroke: 'var(--muted-foreground)', strokeWidth: 1.5, ...(target?.status === 'running' ? { strokeDasharray: '5 4' } : {}) } }
  }),
)
</script>

<template>
  <div ref="root" class="relative h-[36rem] overflow-hidden rounded-lg border bg-card/40" role="group" aria-label="Workflow graph" data-testid="graph" :data-direction="direction">
    <ToggleGroup
      type="single"
      :model-value="direction"
      aria-label="Graph direction"
      class="absolute right-2 top-2 z-10 border bg-background"
      data-testid="graph-direction"
      @update:model-value="(v) => v && (direction = v as GraphDirection)"
    >
      <ToggleGroupItem value="TB" aria-label="Top to bottom" title="Top to bottom"><ArrowDown class="size-3.5" /></ToggleGroupItem>
      <ToggleGroupItem value="LR" aria-label="Left to right" title="Left to right"><ArrowRight class="size-3.5" /></ToggleGroupItem>
    </ToggleGroup>
    <ClientOnly>
      <VueFlow id="workflow-graph" :nodes="nodes" :edges="edges" :nodes-connectable="false" :min-zoom="0.3" :max-zoom="1.5" fit-view-on-init @node-click="({ node }) => emit('select', node.id)">
        <template #node-step="nodeProps"><StepNode v-bind="nodeProps" /></template>
        <Background pattern-color="var(--ui-border)" :gap="20" />
        <Controls position="bottom-left" />
        <MiniMap pannable zoomable class="!hidden sm:!block" />
      </VueFlow>
      <template #fallback><Skeleton class="size-full" /></template>
    </ClientOnly>
  </div>
</template>
