import type { Ref } from 'vue'
import type { ConsoleAction } from './useConsoleActions'
import type { CommandItem, Tone } from '../types/presentation'
import { documentationNavigation, operationalNavigation } from '../utils/navigation'
import { useEnvironment } from './useEnvironment'
export function useConsoleShell(toggleTheme: () => void, actions: Readonly<Ref<ConsoleAction[]>>) {
  const scope = useEnvironment()
  const ns = useNamespaceFilter()
  const collapsed = ref(false), mobileOpen = ref(false), profileOpen = ref(false)
  const commandOpen = ref(false), query = ref(''), active = ref(0), now = ref(Date.now())
  let previousFocus: HTMLElement | null = null
  let clock: ReturnType<typeof setInterval> | undefined
  const selfHostedHiddenPaths = new Set(['/environment-settings', '/licensing', '/connect'])
  const commands = computed<CommandItem[]>(() => [
    ...operationalNavigation.filter(item => item.available && (!scope.selfHosted.value || !selfHostedHiddenPaths.has(item.path))).map(item => ({ id: item.path, title: scope.selfHosted.value && item.path === '/overview' ? 'Live telemetry' : item.label, detail: scope.selfHosted.value ? 'Self-hosted operations' : 'Environment operations', group: 'Navigate', kind: 'navigate' as const, value: item.path })),
    { id: documentationNavigation.path, title: documentationNavigation.label, detail: 'Diátaxis guides, tutorials & reference', group: 'Navigate', kind: 'navigate' as const, value: documentationNavigation.path },
    ...(ns.isFiltered.value ? [{ id: 'scope:clear', title: 'Clear team & service filter', detail: 'Show all teams and worker services', group: 'Teams & Services', kind: 'action' as const, value: '__clear_scope__' }] : []),
    ...ns.teams.value.map(t => ({ id: `team:${t.name}`, title: `Team: ${t.name}`, detail: `${t.services.length} services · ${t.queues.join(', ')}`, group: 'Teams & Services', kind: 'action' as const, value: `__team__:${t.name}` })),
    ...ns.allServices.value.map(s => ({ id: `service:${s.name}`, title: `Service: ${s.name}`, detail: `Team ${s.team} · ${s.language} · ${s.queues.join(', ')}`, group: 'Teams & Services', kind: 'action' as const, value: `__service__:${s.name}` })),
    ...(scope.identity.value?.role === 'admin' && !scope.selfHosted.value ? [{ id: 'connect', title: 'Connect environment', detail: 'Add a Redis connection', group: 'Navigate', kind: 'navigate', value: '/connect' } as CommandItem] : []),
    ...(!scope.selfHosted.value ? [
      { id: 'all', title: 'All environments on this page', detail: 'View the fleet', group: 'Environments', kind: 'environment' as const, value: '' },
      ...scope.environments.value.map(env => ({ id: env.id, title: env.name, detail: env.slug, group: 'Environments', kind: 'environment' as const, value: env.id })),
    ] : []),
    ...actions.value.map(action => ({ id: `action:${action.id}`, title: action.title, detail: action.detail, group: 'Actions', kind: 'action' as const, value: action.id })),
    { id: 'theme', title: 'Toggle color theme', detail: 'Switch light / dark', group: 'Appearance', kind: 'theme', value: '' },
  ])
  const results = computed<CommandItem[]>(() => {
    const text = query.value.trim()
    const matches = commands.value.filter(item => `${item.title} ${item.detail}`.toLowerCase().includes(text.toLowerCase()))
    const jobs = /^jobs?\s+(.{1,200})$/i.exec(text)
    if (jobs) matches.unshift({ id: 'job-search', title: `Search Jobs: ${jobs[1]}`, detail: 'Filter the fetched Jobs page in the selected environment', group: 'Search', kind: 'job-search', value: jobs[1]! })
    return matches
  })
  const health = computed<{ label: string; detail: string; tone: Tone }>(() => {
    if (scope.selfHosted.value) {
      if (scope.fleetError.value) return { label: 'Telemetry unavailable', detail: scope.fleetError.value, tone: 'error' }
      return { label: 'Engine connected', detail: 'Local Redis & Polyglot SDK Gateway (/api/v1/sdk) reporting', tone: 'success' }
    }
    const fleet = scope.lastFleet.value
    const matching = fleet && fleet.environments.every(row => row.environment.organization_id === scope.organization.value && (!scope.environment.value || row.environment.id === scope.environment.value))
    if (scope.fleetError.value) return { label: 'Telemetry unavailable', detail: scope.fleetError.value, tone: 'error' }
    if (matching && fleet.environments.length) {
      if (!scope.demo.value && now.value - Date.parse(fleet.observed_at) > 45000) return { label: 'Observations stale', detail: 'Last fleet response is older than 45 seconds', tone: 'warning' }
      const failed = fleet.environments.filter(row => row.error).length
      return { label: failed ? `${failed} unavailable` : 'Environments healthy', detail: `${fleet.environments.length - failed} of ${fleet.environments.length} reporting${scope.demo.value ? ' · demo snapshot' : ''}`, tone: failed ? 'warning' : 'success' }
    }
    return { label: scope.environmentsLoading.value ? 'Reading status' : scope.environments.value.length ? 'Awaiting telemetry' : 'No environments', detail: 'Connection observations for the selected scope', tone: 'neutral' }
  })
  function setCollapsed(value: boolean) { collapsed.value = value; localStorage.setItem('joobqui.sidebar', value ? 'collapsed' : 'expanded') }
  async function focusSwitcher(kind: string) { setCollapsed(false); if (window.innerWidth < 1024) mobileOpen.value = true; await nextTick(); document.getElementById(kind === 'workspace' ? 'org-switch' : 'env-switch')?.focus() }
  async function execute(item?: CommandItem) {
    if (!item) return
    commandOpen.value = false
    if (item.kind === 'environment') scope.switchEnvironment(item.value)
    else if (item.kind === 'theme') toggleTheme()
    else if (item.kind === 'job-search') await navigateTo({ path: '/jobs', query: { ...(scope.demo.value ? { demo: '1' } : {}), q: item.value } })
    else if (item.kind === 'action') {
      if (item.value === '__clear_scope__') ns.clearFilter()
      else if (item.value.startsWith('__team__:')) ns.setTeam(item.value.slice('__team__:'.length))
      else if (item.value.startsWith('__service__:')) ns.setService(item.value.slice('__service__:'.length))
      else await actions.value.find(action => action.id === item.value)?.run()
    }
    else await navigateTo({ path: item.value, query: scope.demo.value ? { demo: '1' } : {} })
  }
  function outside(event: PointerEvent) {
    if (profileOpen.value && event.target instanceof Element && !event.target.closest('#console-profile, #profile-trigger')) profileOpen.value = false
  }
  function keydown(event: KeyboardEvent) {
    if (!scope.identity.value) return
    if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === 'k') { event.preventDefault(); commandOpen.value = !commandOpen.value; return }
    if ((event.metaKey || event.ctrlKey) && event.key === '\\') { event.preventDefault(); setCollapsed(!collapsed.value); return }
    if (event.key === 'Escape') { if (profileOpen.value) document.getElementById('profile-trigger')?.focus(); mobileOpen.value = false; profileOpen.value = false; commandOpen.value = false }
    if (mobileOpen.value && event.key === 'Tab') {
      const elements = [...(document.getElementById('console-sidebar')?.querySelectorAll<HTMLElement>('button:not([disabled]), select:not([disabled]), a[href]') ?? [])].filter(element => element.offsetParent !== null)
      const first = elements[0], last = elements.at(-1)
      if (event.shiftKey && document.activeElement === first) { event.preventDefault(); last?.focus() }
      else if (!event.shiftKey && document.activeElement === last) { event.preventDefault(); first?.focus() }
    }
    if (!commandOpen.value) return
    if (event.key === 'ArrowDown' || event.key === 'ArrowUp') { event.preventDefault(); const delta = event.key === 'ArrowDown' ? 1 : -1; active.value = (active.value + delta + results.value.length) % Math.max(1, results.value.length); document.getElementById(`command-result-${active.value}`)?.scrollIntoView({ block: 'nearest' }) }
    if (event.key === 'Enter') { event.preventDefault(); void execute(results.value[active.value]) }
  }
  watch(mobileOpen, async value => { await nextTick(); document.getElementById(value ? 'console-sidebar' : 'mobile-nav-trigger')?.querySelector<HTMLElement>(value ? 'button, select, a' : 'button')?.focus(); if (!value) document.getElementById('mobile-nav-trigger')?.focus() })
  watch(scope.identity, value => { if (!value) { commandOpen.value = false; mobileOpen.value = false; profileOpen.value = false; query.value = '' } })
  watch(query, () => { active.value = 0 })
  watch([scope.organization, scope.environment], () => { commandOpen.value = false; profileOpen.value = false; mobileOpen.value = false; query.value = '' })
  watch(commandOpen, async value => {
    await nextTick()
    const dialog = document.getElementById('console-command') as HTMLDialogElement | null
    if (!dialog) return
    if (value) { previousFocus = document.activeElement as HTMLElement; query.value = ''; active.value = 0; profileOpen.value = false; if (!dialog.open) dialog.showModal(); document.getElementById('console-command-input')?.focus() }
    else { dialog.close(); previousFocus?.focus() }
  })
  onMounted(() => { collapsed.value = localStorage.getItem('joobqui.sidebar') === 'collapsed'; document.addEventListener('keydown', keydown); document.addEventListener('pointerdown', outside); clock = setInterval(() => { now.value = Date.now() }, 5000) })
  onScopeDispose(() => { document.removeEventListener('keydown', keydown); document.removeEventListener('pointerdown', outside); clearInterval(clock) })
  return { collapsed, mobileOpen, profileOpen, commandOpen, query, active, results, health, setCollapsed, focusSwitcher, execute }
}
