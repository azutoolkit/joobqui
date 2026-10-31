<script setup lang="ts">
import { Handle, Position } from '@vue-flow/core'
import { Check, Cpu, GitBranch, Radio, Circle } from 'lucide-vue-next'
import type { WorkflowNode } from '../types/console'
defineProps<{ node: WorkflowNode; selected: boolean }>()
const emit = defineEmits<{ inspect: [id: string] }>()
const tone = (status: string) => status === 'completed' ? 'text-success' : ['failed', 'error'].includes(status) ? 'text-error' : status === 'running' ? 'text-primary' : 'console-muted'
</script>
<template>
  <button class="workflow-hardware-node pointer-events-auto nodrag nopan relative w-52 rounded-xl border border-base-300 bg-base-100 text-left transition-all duration-200 ease-out" :class="selected ? 'border-primary ring-2 ring-primary/15' : 'hover:border-primary/40'" :aria-label="`Inspect ${node.label}`" :aria-pressed="selected" @click.stop="emit('inspect', node.id)">
    <Handle v-if="node.dependsOn.length" type="target" :position="Position.Left" :connectable="false" class="pointer-events-none" />
    <div class="flex items-center gap-2 border-b border-base-300/70 px-3 py-2 text-[9px] console-muted"><Radio v-if="node.kind === 'Signal'" class="size-3" /><GitBranch v-else-if="node.kind === 'Child workflow'" class="size-3" /><Cpu v-else class="size-3" /><span>{{ node.kind }}</span><span class="workflow-status-led ml-auto size-1.5 rounded-full" :class="node.status === 'completed' ? 'bg-success' : node.status === 'running' ? 'bg-primary motion-safe:animate-pulse' : ['failed', 'error'].includes(node.status) ? 'bg-error' : 'bg-base-content/30'" aria-hidden="true" /></div>
    <div class="px-3 py-3"><span class="block truncate text-[12px] font-semibold" :title="node.label">{{ node.label }}</span><span class="mt-2 flex items-center gap-1.5 text-[10px]" :class="tone(node.status)"><Check v-if="node.status === 'completed'" class="size-3" /><Radio v-else-if="node.status === 'running'" class="size-3" /><Circle v-else class="size-2.5" />{{ node.status }}</span><span class="console-muted mt-3 block truncate font-mono text-[9px]" :title="node.duration">{{ node.duration }}</span></div>
    <div class="flex items-center justify-between border-t border-base-300/70 bg-base-200/40 px-3 py-1.5 font-mono text-[8px] console-muted"><span class="max-w-40 truncate" :title="node.id">{{ node.id }}</span><span aria-hidden="true" class="size-1 rounded-full border border-base-content/20" /></div>
    <Handle type="source" :position="Position.Right" :connectable="false" class="pointer-events-none" />
  </button>
</template>
