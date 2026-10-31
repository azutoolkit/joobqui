<script setup lang="ts">
import { VueFlow, useVueFlow } from '@vue-flow/core'
import { Background } from '@vue-flow/background'
import { Controls, ControlButton } from '@vue-flow/controls'
import { MiniMap } from '@vue-flow/minimap'
import { GitBranch, Maximize2, Minus, Plus, ShieldCheck } from 'lucide-vue-next'
import type { Workflow } from '../types/console'
import type { WorkflowGraph } from '../utils/workflowGraph'
import '@vue-flow/core/dist/style.css'
import '@vue-flow/core/dist/theme-default.css'
import '@vue-flow/controls/dist/style.css'
import '@vue-flow/minimap/dist/style.css'
const props = withDefaults(defineProps<{ workflow: Workflow | null; graph: WorkflowGraph; selectedNode: string | null; demo: boolean; loading?: boolean; copyStatus?: 'idle' | 'copying' | 'copied' | 'error'; copyError?: string }>(), { loading: false, copyStatus: 'idle', copyError: '' })
const emit = defineEmits<{ select: [id: string]; demo: []; executions: []; copy: [value: unknown] }>()
const graphId = `workflow-${useId()}`, flow = useVueFlow({ id: graphId })
const details = computed(() => props.workflow?.nodes.find(node => node.id === props.selectedNode))
function listKey(event: KeyboardEvent) {
  if (!['ArrowDown', 'ArrowUp', 'ArrowLeft', 'ArrowRight', 'Home', 'End'].includes(event.key)) return
  const buttons = [...(event.currentTarget as HTMLElement).querySelectorAll<HTMLButtonElement>('button[data-step]')]
  const index = buttons.findIndex(button => button === document.activeElement)
  if (index < 0) return
  event.preventDefault()
  const next = event.key === 'Home' ? 0 : event.key === 'End' ? buttons.length - 1 : Math.max(0, Math.min(buttons.length - 1, index + (['ArrowDown', 'ArrowRight'].includes(event.key) ? 1 : -1)))
  buttons[next]?.focus()
}
</script>
<template>
  <section class="workflow-explorer space-y-4" aria-label="Workflow dependency explorer" :aria-busy="loading">
    <header class="flex flex-wrap items-center justify-between gap-3"><div><p class="console-eyebrow console-muted mb-2">Execution explorer</p><h1 class="text-2xl font-semibold tracking-tight">Follow every dependency.</h1><p class="console-muted mt-2 text-xs">Inspect the work, the waits, and what comes next.</p></div><span class="inline-flex items-center gap-1.5 rounded-full border border-base-300 bg-base-100/80 px-2.5 py-1.5 text-[10px] console-muted"><ShieldCheck class="size-3" />{{ demo ? 'Deterministic demo · read-only' : 'Read-only graph' }}</span></header>
    <div v-if="graph.error" class="rounded-lg border border-error/25 bg-error/5 p-4 text-xs text-error" role="alert">{{ graph.error }}</div>
    <div v-else-if="!workflow && !loading" class="console-panel p-12 text-center"><GitBranch class="mx-auto mb-4 size-9 text-primary" /><h2 class="text-sm font-semibold">No published dependency graph</h2><p class="console-muted mx-auto mt-3 max-w-lg text-xs leading-relaxed">Execution metadata and Redis history remain available. Publish a dependency observation from the customer worker to inspect this run. Live failures never substitute demo data.</p><div class="mt-5 flex flex-wrap justify-center gap-2"><button class="btn btn-outline btn-sm text-xs" @click="emit('executions')">View execution list</button><button class="btn btn-primary btn-sm text-xs" @click="emit('demo')">Explore workflow demo</button></div></div>
    <template v-else>
      <div class="console-panel flex min-h-16 flex-wrap items-center gap-3 px-4 py-3"><span class="grid size-8 place-items-center rounded-lg border border-primary/15 bg-primary/8 text-primary"><GitBranch class="size-4" /></span><div class="min-w-0"><h2 class="text-xs font-semibold">{{ workflow?.name ?? 'Loading workflow' }}</h2><p class="console-muted mt-1 break-all font-mono text-[9px]">{{ workflow?.id ?? 'Waiting for definition…' }}</p></div><span v-if="workflow" class="ml-auto rounded-full bg-primary/10 px-2 py-1 font-mono text-[10px] text-primary">{{ workflow.status }}</span><span class="console-muted font-mono text-[9px]">{{ graph.nodes.length }} steps · {{ graph.edges.length }} dependencies</span></div>
      <div class="grid min-w-0 gap-4 xl:grid-cols-[minmax(0,1fr)_18rem]">
        <div class="workflow-canvas console-panel console-grid relative h-[540px] min-w-0 overflow-hidden" aria-label="Workflow dependency graph">
          <div v-if="loading" class="absolute inset-6 grid grid-cols-3 items-center gap-6" aria-label="Loading workflow graph"><div v-for="i in 3" :key="i" class="skeleton h-32 rounded-xl" /></div>
          <VueFlow v-else :id="graphId" :nodes="graph.nodes" :edges="graph.edges" :nodes-draggable="false" :nodes-connectable="false" :nodes-focusable="false" :elements-selectable="false" fit-view-on-init :min-zoom="0.1" :max-zoom="2" :zoom-on-double-click="false">
            <Background pattern-color="var(--color-base-300)" :gap="24" :size="1" />
            <Controls :show-interactive="false"><template #control-zoom-in><ControlButton aria-label="Zoom in" @click="flow.zoomIn()"><Plus class="size-3.5" /></ControlButton></template><template #control-zoom-out><ControlButton aria-label="Zoom out" @click="flow.zoomOut()"><Minus class="size-3.5" /></ControlButton></template><template #control-fit-view><ControlButton aria-label="Fit graph to view" @click="flow.fitView({ padding: 0.16 })"><Maximize2 class="size-3.5" /></ControlButton></template></Controls>
            <MiniMap :pannable="true" :zoomable="true" node-color="var(--color-primary)" mask-color="color-mix(in srgb, var(--color-base-200) 75%, transparent)" />
            <template #node-activity="{ data }"><WorkflowNodeCard :node="data" :selected="selectedNode === data.id" @inspect="emit('select', $event)" /></template>
          </VueFlow>
          <div class="pointer-events-none absolute left-3 top-3 rounded-md border border-base-300 bg-base-100/80 px-2 py-1 font-mono text-[9px] console-muted backdrop-blur-md">{{ demo ? 'DEMO FIXTURE' : 'PUBLISHED DEFINITION' }} · PAN / ZOOM / INSPECT</div>
        </div>
        <aside class="console-panel max-h-[540px] min-h-64 overflow-auto p-4" aria-live="polite"><h2 class="text-xs font-semibold">Step inspector</h2><template v-if="loading"><div v-for="i in 5" :key="i" class="skeleton mt-5 h-5 w-full" /></template><template v-else-if="details"><p class="mt-4 text-sm font-semibold">{{ details.label }}</p><p class="console-muted mt-2 break-all font-mono text-[9px]">{{ details.id }}</p><dl class="my-5 grid grid-cols-2 gap-4 text-[10px]"><div><dt class="console-muted">Kind</dt><dd class="mt-1">{{ details.kind }}</dd></div><div><dt class="console-muted">Status</dt><dd class="mt-1 font-mono" :class="details.status === 'completed' ? 'text-success' : details.status === 'running' ? 'text-primary' : 'console-muted'">{{ details.status }}</dd></div><div class="col-span-2"><dt class="console-muted">Duration / wait</dt><dd class="mt-1 font-mono">{{ details.duration }}</dd></div><div class="col-span-2"><dt class="console-muted">Depends on</dt><dd class="mt-1 break-all font-mono">{{ details.dependsOn.join(', ') || 'Root step' }}</dd></div></dl><JsonPayload :value="details" filename="step.json" :copy-status="copyStatus" :copy-error="copyError" @copy="emit('copy', $event)" /></template><div v-else class="py-10 text-center"><GitBranch class="mx-auto mb-3 size-7 text-primary/60" /><p class="console-muted text-xs leading-relaxed">Select a hardware card or use the accessible step list to inspect dependencies.</p></div></aside>
      </div>
      <details class="console-panel p-4"><summary class="cursor-pointer text-xs font-medium">Accessible step details <span class="console-muted ml-2 font-mono text-[9px]">{{ graph.nodes.length }} steps · arrow keys navigate</span></summary><div class="mt-4 grid gap-2 sm:grid-cols-2 lg:grid-cols-3" @keydown="listKey"><button v-for="node in workflow?.nodes ?? []" :key="node.id" :data-step="node.id" class="btn btn-ghost h-auto justify-start border border-base-300 p-3 text-left text-xs" :aria-pressed="selectedNode === node.id" @click="emit('select', node.id)"><span class="size-1.5 rounded-full" :class="node.status === 'completed' ? 'bg-success' : node.status === 'running' ? 'bg-primary' : 'bg-base-content/30'" />{{ node.label }}<span class="console-muted ml-auto font-mono text-[9px]">{{ node.status }}</span></button></div></details>
    </template>
  </section>
</template>
