import { LayoutDashboard, KeyRound, ScrollText, ShieldCheck, Settings2, BookOpen, Crown } from 'lucide-vue-next'
// Control Plane License & Deployment Portal navigation (no queue/job/workflow operations or environment connections).
export const operationalNavigation = [
  { path: '/', label: 'Overview', icon: LayoutDashboard, available: true, section: 'workspace' as const },
  { path: '/licensing', label: 'Deployments & licensing', icon: ShieldCheck, available: true, section: 'workspace' as const },
  { path: '/access', label: 'Organization admins', icon: KeyRound, available: true, section: 'workspace' as const },
  { path: '/audit', label: 'Audit', icon: ScrollText, available: true, section: 'workspace' as const },
  { path: '/security', label: 'Security', icon: ShieldCheck, available: true, section: 'workspace' as const },
  { path: '/settings', label: 'Settings', icon: Settings2, available: true, section: 'workspace' as const },
]
export const platformCreatorNavigation = { path: '/platform', label: 'Platform creator', icon: Crown, available: true, section: 'platform' as const }
export const documentationNavigation = { path: '/documentation', label: 'Documentation', icon: BookOpen, available: true }
