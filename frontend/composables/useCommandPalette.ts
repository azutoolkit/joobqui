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
  const router = useRouter()
  const setAll = async (paused: boolean) => {
    const failed = await queues.setAllPaused(paused)
    if (failed.length) throw new Error(`Could not change: ${failed.join(', ')}`)
  }
  const go = (to: string) => () => void router.push(to)

  const commands: Command[] = [
    { id: 'go-overview', label: 'Overview', icon: LayoutDashboard, group: 'Navigate', run: go('/') },
    { id: 'go-workflows', label: 'Workflows', icon: GitBranch, group: 'Navigate', run: go('/workflows') },
    { id: 'go-queues', label: 'Queues', icon: Layers, group: 'Navigate', run: go('/queues') },
    { id: 'go-dlq', label: 'Dead letter queue', icon: AlertTriangle, group: 'Navigate', run: go('/dlq') },
    { id: 'go-workers', label: 'Workers', icon: Cpu, group: 'Navigate', run: go('/workers') },
    { id: 'go-settings', label: 'Settings', icon: Settings, group: 'Navigate', run: go('/settings') },
    { id: 'pause-all', label: 'Pause all queues', hint: 'stops new jobs being picked up', icon: Activity, group: 'Actions', run: () => setAll(true) },
    { id: 'resume-all', label: 'Resume all queues', icon: Activity, group: 'Actions', run: () => setAll(false) },
    { id: 'test-workflow', label: 'Trigger test workflow', icon: GitBranch, group: 'Actions', run: async () => void router.push(`/workflows/${encodeURIComponent((await useJoobqApi().triggerTestWorkflow()).id)}`) },
  ]

  return { open: computed({ get: () => ui.commandOpen, set: (v) => (ui.commandOpen = v) }), commands }
}
