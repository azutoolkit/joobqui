import { useEnvironment } from './useEnvironment'
import { demoWorkflows } from '../utils/fixtures'
export function useWorkflows() {
  const { demo, organization, environment } = useEnvironment()
  const selected = ref<string | null>(null)
  watch([organization, environment, demo], () => { selected.value = null })
  const workflows = computed(() => demo.value ? demoWorkflows.map(workflow => ({ ...workflow, id: `${organization.value}:${environment.value || 'fleet'}:${workflow.id}` })) : [])
  const workflow = computed(() => workflows.value.find(item => item.id === selected.value) ?? workflows.value[0] ?? null)
  return { workflows, workflow, selected, demo }
}
