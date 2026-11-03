import { useEnvironment } from './useEnvironment'
import { useJsonClipboard } from './useJsonClipboard'
import { demoWorkflows } from '../utils/fixtures'
import { workflowGraph } from '../utils/workflowGraph'
export function useWorkflows() {
  const { demo, organization, environment } = useEnvironment(), clipboard = useJsonClipboard()
  const selectedNode = ref<string | null>(null), view = ref<'executions' | 'graph'>(demo.value ? 'graph' : 'executions')
  const scopeKey = computed(() => `${organization.value}:${environment.value}:${demo.value}`)
  watch([organization, environment, demo], () => { selectedNode.value = null; clipboard.reset() })
  watch(demo, value => { view.value = value ? 'graph' : 'executions' })
  const workflows = computed(() => demo.value ? demoWorkflows.map(workflow => ({ ...workflow, id: `${organization.value}:${environment.value || 'fleet'}:${workflow.id}` })) : [])
  const workflow = computed(() => workflows.value[0] ?? null)
  const graph = computed(() => workflowGraph(workflow.value))
  watch(selectedNode, clipboard.reset)
  function inspect(id: string) { if (workflow.value?.nodes.some(node => node.id === id)) selectedNode.value = id }
  return { workflow, graph, selectedNode, scopeKey, view, inspect, clipboard, demo }
}
