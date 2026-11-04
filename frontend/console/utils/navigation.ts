import { LayoutDashboard, GitBranch, Boxes, Archive, Layers3, ListTodo, AlertTriangle, Server, Bell, Timer, CalendarCheck, KeyRound, ScrollText, ShieldCheck, Settings2, PlugZap, BookOpen } from 'lucide-vue-next'
// The complete tenant product map uses only scoped /v1 APIs.
export const operationalNavigation = [
  // Operations (Queues, Jobs & Fleet)
  { path: '/', label: 'Overview', icon: LayoutDashboard, available: true, section: 'operations' as const },
  { path: '/overview', label: 'Environment activity', icon: LayoutDashboard, available: true, section: 'operations' as const },
  { path: '/queues', label: 'Queues', icon: Layers3, available: true, section: 'operations' as const },
  { path: '/jobs', label: 'Jobs', icon: ListTodo, available: true, section: 'operations' as const },
  { path: '/dlq', label: 'Dead letters', icon: AlertTriangle, available: true, section: 'operations' as const },
  { path: '/workers', label: 'Workers', icon: Server, available: true, section: 'operations' as const },
  { path: '/schedules', label: 'Schedules', icon: Timer, available: true, section: 'operations' as const },
  { path: '/alerts', label: 'Alerts', icon: Bell, available: true, section: 'operations' as const },
  { path: '/environment-settings', label: 'Environment settings', icon: Settings2, available: true, section: 'operations' as const },
  // Workflows (Orchestration, Schedules, Versioning & Archive)
  { path: '/workflows', label: 'Workflows', icon: GitBranch, available: true, section: 'workflows' as const },
  { path: '/workflow-schedules', label: 'Workflow schedules', icon: CalendarCheck, available: true, section: 'workflows' as const },
  { path: '/workflow-builds', label: 'Worker builds', icon: Boxes, available: true, section: 'workflows' as const },
  { path: '/workflow-archive', label: 'Workflow archive', icon: Archive, available: true, section: 'workflows' as const },
  // Workspace / Instance
  { path: '/access', label: 'Access', icon: KeyRound, available: true, section: 'workspace' as const },
  { path: '/licensing', label: 'Deployments & licensing', icon: ShieldCheck, available: true, section: 'workspace' as const },
  { path: '/audit', label: 'Audit', icon: ScrollText, available: true, section: 'workspace' as const },
  { path: '/security', label: 'Security', icon: ShieldCheck, available: true, section: 'workspace' as const },
  { path: '/settings', label: 'Settings', icon: Settings2, available: true, section: 'workspace' as const },
]
export const environmentConnectionNavigation = { path: '/connect', label: 'Connect environment', icon: PlugZap, available: true, section: 'workspace' as const }
export const documentationNavigation = { path: '/documentation', label: 'Documentation', icon: BookOpen, available: true }
