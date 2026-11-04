import type { Ref } from 'vue'
import type { ConsoleAction } from './useConsoleActions'
import type { CommandItem, Tone } from '../types/presentation'
import { documentationNavigation, operationalNavigation, platformCreatorNavigation } from '../utils/navigation'
import { useEnvironment } from './useEnvironment'
export function useConsoleShell(toggleTheme: () => void, actions: Readonly<Ref<ConsoleAction[]>>) {
  const scope = useEnvironment()
  const ns = useNamespaceFilter()
  const collapsed = ref(false), mobileOpen = ref(false), profileOpen = ref(false)
  const commandOpen = ref(false), query = ref(''), active = ref(0), now = ref(Date.now())
  let previousFocus: HTMLElement | null = null
  let clock: ReturnType<typeof setInterval> | undefined
  const commands = computed<CommandItem[]>(() => [
    ...operationalNavigation.filter(item => item.available).map(item => ({ id: item.path, title: item.label, detail: 'License & deployment management', group: 'Navigate', kind: 'navigate' as const, value: item.path })),
    ...(scope.identity.value?.platform_admin ? [{ id: platformCreatorNavigation.path, title: platformCreatorNavigation.label, detail: 'Manage all customer organizations and deployments', group: 'Navigate', kind: 'navigate' as const, value: platformCreatorNavigation.path }] : []),
    { id: documentationNavigation.path, title: documentationNavigation.label, detail: 'Self-hosted deployment & licensing guide', group: 'Navigate', kind: 'navigate' as const, value: documentationNavigation.path },
    ...actions.value.map(action => ({ id: `action:${action.id}`, title: action.title, detail: action.detail, group: 'Actions', kind: 'action' as const, value: action.id })),
    { id: 'theme', title: 'Toggle color theme', detail: 'Switch light / dark', group: 'Appearance', kind: 'theme', value: '' },
  ])
  const results = computed<CommandItem[]>(() => {
    const text = query.value.trim()
    return commands.value.filter(item => `${item.title} ${item.detail}`.toLowerCase().includes(text.toLowerCase()))
  })
  const health = computed<{ label: string; detail: string; tone: Tone }>(() => {
    if (scope.identity.value?.platform_admin) {
      return { label: 'Platform Creator', detail: 'Global license & deployment authority enabled', tone: 'primary' }
    }
    return { label: 'License Portal', detail: 'Self-service license & deployment management', tone: 'success' }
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
