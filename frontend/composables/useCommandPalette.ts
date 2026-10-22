import { Activity, AlertTriangle, Cpu, GitBranch, Layers, LayoutDashboard, Settings } from 'lucide-vue-next'
import type { Component } from 'vue'

export interface Command {
  id: string
  label: string
  hint?: string
  icon: Component
  group: 'Navigate' | 'Actions'
  run: () => void | Promise<void>
}

/** Commands behind ⌘K: navigation plus the quick actions from the overview. */
export function useCommandPalette() {
  const ui = useUiStore()
  const queues = useQueueStore()
  const workflows = useWorkflowStore()
  const router = useRouter()
  const go = (to: string) => () => void router.push(to)

  const commands: Command[] = [
    { id: 'go-overview', label: 'Overview', icon: LayoutDashboard, group: 'Navigate', run: go('/') },
    { id: 'go-workflows', label: 'Workflows', icon: GitBranch, group: 'Navigate', run: go('/workflows') },
    { id: 'go-queues', label: 'Queues', icon: Layers, group: 'Navigate', run: go('/queues') },
    { id: 'go-dlq', label: 'Dead letter queue', icon: AlertTriangle, group: 'Navigate', run: go('/dlq') },
    { id: 'go-workers', label: 'Workers', icon: Cpu, group: 'Navigate', run: go('/workers') },
    { id: 'go-settings', label: 'Settings', icon: Settings, group: 'Navigate', run: go('/settings') },
    { id: 'pause-all', label: 'Pause all queues', hint: 'stops new jobs being picked up', icon: Activity, group: 'Actions', run: () => void queues.setAllPaused(true) },
    { id: 'resume-all', label: 'Resume all queues', icon: Activity, group: 'Actions', run: () => void queues.setAllPaused(false) },
    { id: 'test-workflow', label: 'Trigger test workflow', icon: GitBranch, group: 'Actions', run: async () => void router.push(`/workflows/${encodeURIComponent((await getApiSafe().triggerTestWorkflow()).id)}`) },
  ]
  const getApiSafe = () => useJoobqApi()

  void workflows // keep the store warm so a started workflow shows up in the list

  return { open: computed({ get: () => ui.commandOpen, set: (v) => (ui.commandOpen = v) }), commands }
}
