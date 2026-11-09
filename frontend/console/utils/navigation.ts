import { LayoutDashboard, KeyRound, ScrollText, ShieldCheck, Settings2, BookOpen, Crown } from 'lucide-vue-next'
// Control Plane License & Deployment Portal navigation (no queue/job/workflow operations or environment connections).
export const operationalNavigation = [
  { path: '/', label: 'Overview', icon: LayoutDashboard, available: true, section: 'workspace' as const },
  { path: '/licensing', label: 'Deployments & licensing', icon: ShieldCheck, available: true, section: 'workspace' as const },
  { path: '/access', label: 'Members', icon: KeyRound, available: true, section: 'workspace' as const },
  { path: '/audit', label: 'Audit', icon: ScrollText, available: true, section: 'workspace' as const },
  { path: '/security', label: 'Security', icon: ShieldCheck, available: true, section: 'workspace' as const },
  { path: '/settings', label: 'Settings', icon: Settings2, available: true, section: 'workspace' as const },
]
export const platformCreatorNavigation = { path: '/platform', label: 'Platform creator', icon: Crown, available: true, section: 'platform' as const }
import { DOCS_URL } from '../../utils/links'
/** The documentation is the public site: an outside link, not a page of the portal. */
export const documentationNavigation = { href: DOCS_URL, label: 'Documentation', icon: BookOpen, available: true }
