import { LayoutDashboard, GitBranch, Boxes, Archive, Layers3, ListTodo, AlertTriangle, Server, Bell, Timer, CalendarCheck, KeyRound, ScrollText, ShieldCheck, Settings2, PlugZap, BookOpen } from 'lucide-vue-next'
// The complete tenant product map uses only scoped /v1 APIs.
export const operationalNavigation = [
  { path: '/', label: 'Overview', icon: LayoutDashboard, available: true },
  { path: '/overview', label: 'Environment activity', icon: LayoutDashboard, available: true },
  { path: '/workflows', label: 'Workflows', icon: GitBranch, available: true },
  { path: '/workflow-builds', label: 'Worker builds', icon: Boxes, available: true },
  { path: '/workflow-archive', label: 'Workflow archive', icon: Archive, available: true },
  { path: '/queues', label: 'Queues', icon: Layers3, available: true },
  { path: '/jobs', label: 'Jobs', icon: ListTodo, available: true },
  { path: '/dlq', label: 'Dead letters', icon: AlertTriangle, available: true },
  { path: '/workers', label: 'Workers', icon: Server, available: true },
  { path: '/alerts', label: 'Alerts', icon: Bell, available: true },
  { path: '/schedules', label: 'Schedules', icon: Timer, available: true },
  { path: '/workflow-schedules', label: 'Workflow schedules', icon: CalendarCheck, available: true },
  { path: '/environment-settings', label: 'Environment settings', icon: Settings2, available: true },
  { path: '/access', label: 'Access', icon: KeyRound, available: true },
  { path: '/audit', label: 'Audit', icon: ScrollText, available: true },
  { path: '/security', label: 'Security', icon: ShieldCheck, available: true },
  { path: '/settings', label: 'Settings', icon: Settings2, available: true },
]
export const environmentConnectionNavigation = { path: '/connect', label: 'Connect environment', icon: PlugZap, available: true }
export const documentationNavigation = { path: '/documentation', label: 'Documentation', icon: BookOpen, available: true }
