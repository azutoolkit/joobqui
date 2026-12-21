import { Activity, AlertTriangle, BookOpen, Cpu, GitBranch, Layers, LayoutDashboard, Settings } from 'lucide-vue-next'
import type { Component } from 'vue'
import { shortId } from '~/utils/format'
import { DOCS_URL } from '~/utils/links'

export interface Command {
  id: string
  label: string
  hint?: string
  icon: Component
  group: 'Navigate' | 'Actions' | 'Workflows'
  /** Changes state on the server: disabled for viewers. */
  needsOperator?: boolean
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
    { id: 'go-workflow-schedules', label: 'Workflow schedules', icon: GitBranch, group: 'Navigate', run: go('/workflow-schedules') },
    { id: 'go-workflow-builds', label: 'Worker builds', icon: GitBranch, group: 'Navigate', run: go('/workflow-builds') },
    { id: 'go-workflow-archive', label: 'Workflow archive', icon: GitBranch, group: 'Navigate', run: go('/workflow-archive') },
    { id: 'go-queues', label: 'Queues', icon: Layers, group: 'Navigate', run: go('/queues') },
    { id: 'go-dlq', label: 'Dead letter queue', icon: AlertTriangle, group: 'Navigate', run: go('/dlq') },
    { id: 'go-workers', label: 'Workers', icon: Cpu, group: 'Navigate', run: go('/workers') },
    { id: 'go-settings', label: 'Settings', icon: Settings, group: 'Navigate', run: go('/settings') },
    { id: 'go-documentation', label: 'Documentation', icon: BookOpen, group: 'Navigate', hint: 'opens azutoolkit.org/docs/joobq in a new tab', run: () => void window.open(DOCS_URL, '_blank', 'noopener') },
    ...(['running', 'failed', 'completed'] as const).map((status) => ({
      id: `filter-${status}`, label: `Show ${status} workflows`, icon: GitBranch, group: 'Workflows' as const, run: go(`/workflows?status=${status}`),
    })),
    { id: 'pause-all', label: 'Pause all queues', hint: 'stops new jobs being picked up', icon: Activity, group: 'Actions', needsOperator: true, run: () => setAll(true) },
    { id: 'resume-all', label: 'Resume all queues', icon: Activity, group: 'Actions', needsOperator: true, run: () => setAll(false) },
    { id: 'test-workflow', label: 'Trigger test workflow', icon: GitBranch, group: 'Actions', needsOperator: true, run: async () => void router.push(`/workflows/${encodeURIComponent((await useJoobqApi().triggerTestWorkflow()).id)}`) },
  ]

  /** Finds workflows by id or name on the server (as the user types in the palette). Activity parameters are not searchable through the contract yet. */
  async function findWorkflows(text: string): Promise<Command[]> {
    const api = useJoobqApi()
    const { items } = await api.workflows.list({ search: text, limit: 8 })
    return items.map((w) => ({ id: `wf-${w.id}`, label: `${w.name} · ${shortId(w.id, 10)}`, hint: w.status.replace('_', ' '), icon: GitBranch, group: 'Workflows' as const, run: go(`/workflows/${encodeURIComponent(w.id)}`) }))
  }

  return { findWorkflows, open: computed({ get: () => ui.commandOpen, set: (v) => (ui.commandOpen = v) }), commands }
}
