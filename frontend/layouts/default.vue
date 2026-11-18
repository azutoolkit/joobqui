<script setup lang="ts">
import { ChevronsLeft, ChevronsRight, Cpu, FlaskConical, Layers, LogOut, Menu, Moon, Search, ShieldCheck, Sun, Users, X } from 'lucide-vue-next'

const ui = useUiStore()
const workers = useWorkerStore()
const ns = useNamespaceFilter()
// Trial mode: how long the trial key lasts, for the banner.
const trial = useTrialStatus()
const trialDays = computed(() => (trial.value ? trialDaysLeft(trial.value) : 0))
const { role } = useRole()
const colorMode = useColorMode()
const mobileNav = ref(false)
const router = useRouter()

onMounted(() => {
  void workers.load().catch(() => {})
})
useIntervalFn(() => {
  if (ui.mode === 'live') void workers.load().catch(() => {})
}, 15_000)

async function signOut() {
  try {
    await useJoobqApi().session.logout()
  } catch (e) {
    return void toastFailure('Could not sign out', e)
  }
  await router.replace('/login')
}
const toggleTheme = () => {
  const next = colorMode.value === 'dark' ? 'light' : 'dark'
  colorMode.preference = next
}
</script>

<template>
  <div class="flex min-h-dvh bg-background text-foreground">
    <a href="#main" class="sr-only z-[60] rounded-md bg-primary px-3 py-2 text-primary-foreground focus:not-sr-only focus:fixed focus:left-3 focus:top-3">Skip to content</a>

    <aside class="console-sidebar sticky top-0 hidden h-dvh shrink-0 flex-col border-r border-border transition-[width] duration-200 md:flex" :class="ui.sidebarCollapsed ? 'w-[4.5rem]' : 'w-[14.75rem]'">
      <div class="flex h-16 shrink-0 items-center gap-2.5 border-b border-border/60" :class="ui.sidebarCollapsed ? 'justify-center' : 'px-5'">
        <span class="grid size-9 shrink-0 place-items-center"><JoobQBrandMark class="size-8" /></span>
        <div v-if="!ui.sidebarCollapsed" class="leading-none">
          <span class="text-[15px] font-semibold tracking-tight text-foreground">JoobQUI</span>
          <span class="mt-1.5 block text-[8px] font-medium tracking-[.14em] text-muted-foreground uppercase">Self-Hosted Console</span>
        </div>
      </div>

      <NavLinks :collapsed="ui.sidebarCollapsed" class="min-h-0 flex-1 overflow-y-auto" />

      <div class="shrink-0 border-t border-border/60" :class="ui.sidebarCollapsed ? 'px-2 py-3' : 'p-4'">
        <p v-if="!ui.sidebarCollapsed" class="mb-2.5 flex items-center gap-2 px-2 text-[10px] text-muted-foreground">
          <ShieldCheck class="size-3 shrink-0 text-success" />
          Your infrastructure. Your control.
        </p>
        <Button variant="ghost" size="sm" class="w-full text-[11px] text-muted-foreground hover:text-foreground" :class="ui.sidebarCollapsed ? 'justify-center px-0' : 'justify-start'" :aria-label="ui.sidebarCollapsed ? 'Expand sidebar' : 'Collapse sidebar'" @click="ui.sidebarCollapsed = !ui.sidebarCollapsed">
          <component :is="ui.sidebarCollapsed ? ChevronsRight : ChevronsLeft" class="size-4" />
          <span v-if="!ui.sidebarCollapsed">Collapse</span>
          <kbd v-if="!ui.sidebarCollapsed" class="ml-auto font-mono text-[10px] text-muted-foreground">⌘\</kbd>
        </Button>
      </div>
    </aside>

    <div class="flex min-w-0 flex-1 flex-col">
      <div v-if="ui.mode === 'mock'" class="flex items-center justify-center gap-2 border-b border-warning/20 bg-card px-4 py-1.5 text-xs text-foreground" role="note">
        <FlaskConical class="size-3.5 text-warning" aria-hidden="true" />
        Mock mode: all data is synthetic and nothing here touches a real queue.
      </div>

      <header class="console-shell-header sticky top-0 z-30 flex min-h-16 flex-wrap items-center gap-2.5 border-b border-border px-4 py-2 md:px-7">
        <Sheet v-model:open="mobileNav">
          <SheetTrigger as-child>
            <Button variant="ghost" size="icon" class="md:hidden" aria-label="Open navigation"><Menu /></Button>
          </SheetTrigger>
          <SheetContent side="left" class="console-sidebar p-0">
            <SheetTitle class="sr-only">Navigation</SheetTitle>
            <div class="flex h-16 items-center gap-2.5 border-b border-border/60 px-5">
              <span class="grid size-8 shrink-0 place-items-center"><JoobQBrandMark class="size-7" /></span>
              <span class="font-semibold tracking-tight">JoobQUI</span>
            </div>
            <NavLinks @navigate="mobileNav = false" />
          </SheetContent>
        </Sheet>

        <Button variant="outline" size="sm" class="h-9 min-w-0 max-w-xs flex-1 justify-start rounded-xl border-input bg-transparent text-xs text-muted-foreground hover:border-primary/40 hover:bg-transparent hover:text-foreground sm:w-56 sm:flex-none" aria-label="Open command palette" @click="ui.commandOpen = true">
          <Search class="size-3.5 shrink-0" /> <span class="truncate">Search or run a command…</span>
          <kbd class="ml-auto hidden rounded border border-border bg-card px-1.5 py-0.5 font-mono text-[10px] sm:inline">⌘K</kbd>
        </Button>

        <div class="flex min-w-0 flex-wrap items-center gap-2" role="group" aria-label="Global team and worker filter">
          <Select :model-value="ns.selectedTeam.value || 'all'" @update:model-value="(v) => ns.setTeam(v === 'all' ? '' : String(v))">
            <SelectTrigger class="h-9 w-44 max-w-44 rounded-xl font-mono text-xs" aria-label="Filter all screens by team" data-testid="global-team-filter">
              <span class="flex min-w-0 flex-1 items-center gap-1.5 truncate">
                <Users class="size-3.5 shrink-0 text-muted-foreground" />
                <span class="truncate"><SelectValue placeholder="All teams" /></span>
              </span>
            </SelectTrigger>
            <SelectContent>
              <SelectItem value="all">All teams ({{ ns.teams.value.length }})</SelectItem>
              <SelectItem v-for="t in ns.teams.value" :key="t.name" :value="t.name">
                {{ t.name }} ({{ t.workerCount }})
              </SelectItem>
            </SelectContent>
          </Select>

          <Select :model-value="ns.selectedWorker.value || 'all'" @update:model-value="(v) => ns.setWorker(v === 'all' ? '' : String(v))">
            <SelectTrigger class="h-9 w-52 max-w-52 rounded-xl font-mono text-xs" aria-label="Filter all screens by worker" data-testid="global-worker-filter">
              <span class="flex min-w-0 flex-1 items-center gap-1.5 truncate">
                <Cpu class="size-3.5 shrink-0 text-muted-foreground" />
                <span class="truncate">{{ ns.selectedWorker.value || `All workers (${ns.workers.value.length})` }}</span>
              </span>
            </SelectTrigger>
            <SelectContent>
              <SelectItem value="all">All workers ({{ ns.workers.value.length }})</SelectItem>
              <SelectItem v-for="w in ns.workers.value" :key="w.id" :value="w.id">
                {{ w.id }} · {{ w.service }}
              </SelectItem>
            </SelectContent>
          </Select>

          <Select v-if="ns.services.value.length > 1" :model-value="ns.selectedService.value || 'all'" @update:model-value="(v) => ns.setService(v === 'all' ? '' : String(v))">
            <SelectTrigger class="hidden h-9 w-48 max-w-48 rounded-xl font-mono text-xs xl:flex" aria-label="Filter all screens by service" data-testid="global-service-filter">
              <span class="flex min-w-0 flex-1 items-center gap-1.5 truncate">
                <Layers class="size-3.5 shrink-0 text-muted-foreground" />
                <span class="truncate"><SelectValue placeholder="All services" /></span>
              </span>
            </SelectTrigger>
            <SelectContent>
              <SelectItem value="all">All services ({{ ns.services.value.length }})</SelectItem>
              <SelectItem v-for="s in ns.services.value" :key="s.name" :value="s.name">
                {{ s.name }} ({{ s.language }})
              </SelectItem>
            </SelectContent>
          </Select>

          <Button
            v-if="ns.isFiltered.value"
            variant="ghost"
            size="sm"
            class="h-9 shrink-0 px-2.5 text-xs text-muted-foreground hover:text-foreground"
            title="Clear team and worker filter"
            data-testid="global-clear-filter"
            @click="ns.clearFilter()"
          >
            <X class="size-3.5" /> Clear
          </Button>
        </div>

        <div class="ml-auto flex shrink-0 items-center gap-1 sm:gap-2">
          <ConnectionPill />
          <Badge v-if="role" :variant="role === 'viewer' ? 'muted' : role === 'admin' ? 'active' : 'secondary'" data-testid="role-badge" :title="`Signed in as ${role}`">{{ role }}</Badge>
          <Button variant="ghost" size="icon" class="text-muted-foreground hover:text-foreground" aria-label="Toggle theme" @click="toggleTheme">
            <ClientOnly><Sun v-if="colorMode.value === 'dark'" /><Moon v-else /><template #fallback><Moon /></template></ClientOnly>
          </Button>
          <Button v-if="ui.mode === 'live'" variant="ghost" size="icon" class="text-muted-foreground hover:text-foreground" aria-label="Sign out" title="Sign out" @click="signOut"><LogOut /></Button>
        </div>
      </header>

      <div
        v-if="trial"
        class="border-b border-border bg-card/80 px-4 py-1.5 text-xs text-foreground md:px-7"
        role="status"
        data-testid="trial-banner"
      >
        <template v-if="trialDays > 0">
          <span class="font-medium">Trial: {{ trialDays }} {{ trialDays === 1 ? 'day' : 'days' }} left.</span>
          This server runs on your trial key. Connect a paid licence in
        </template>
        <template v-else>
          <span class="font-medium">The trial has ended.</span>
          The console is locked and new JoobQ Pro work is refused; workers keep running plain jobs. Connect a paid licence in
        </template>
        <NuxtLink to="/settings?tab=licence" class="underline">Settings</NuxtLink>.
      </div>

      <div
        v-if="!trial && ui.capabilities?.features.pro_lapsed === true"
        class="border-b border-border bg-card/80 px-4 py-1.5 text-xs text-foreground md:px-7"
        role="status"
        data-testid="pro-lapsed-banner"
      >
        <span class="font-medium">The JoobQ Pro key has expired.</span>
        Runs already in flight will finish and can still be signalled or cancelled. Starting workflows, workflow schedules and batches are refused until the licence is renewed at
        <a class="underline" href="https://app.joobq.io" target="_blank" rel="noopener">app.joobq.io</a>.
      </div>

      <div
        v-if="ns.isFiltered.value"
        class="flex flex-wrap items-center justify-between gap-2 border-b border-border bg-card/80 px-4 py-1.5 text-xs md:px-7"
        role="status"
        data-testid="active-scope-banner"
      >
        <div class="flex flex-wrap items-center gap-2">
          <span class="font-medium text-foreground">Active scope:</span>
          <Badge v-if="ns.selectedTeam.value" variant="default" class="font-mono text-[11px]">
            team: {{ ns.selectedTeam.value }}
          </Badge>
          <Badge v-if="ns.selectedWorker.value" variant="active" class="font-mono text-[11px]">
            worker: {{ ns.selectedWorker.value }}
          </Badge>
          <Badge v-if="ns.selectedService.value" variant="secondary" class="font-mono text-[11px]">
            service: {{ ns.selectedService.value }}
          </Badge>
          <span class="text-muted-foreground">
            ({{ ns.matchingWorkers.value.length }} {{ ns.matchingWorkers.value.length === 1 ? 'worker' : 'workers' }} · {{ ns.scopedQueues.value.size }} {{ ns.scopedQueues.value.size === 1 ? 'queue' : 'queues' }})
          </span>
        </div>
        <button type="button" class="font-medium text-primary hover:underline" @click="ns.clearFilter()">
          Reset to all teams &amp; workers
        </button>
      </div>

      <main id="main" class="mx-auto w-full max-w-[1680px] flex-1 space-y-6 p-4 md:p-7" tabindex="-1">
        <slot />
      </main>

      <footer class="mx-4 flex flex-wrap items-center justify-between gap-2 border-t border-border py-4 text-[10px] text-muted-foreground md:mx-7">
        <span class="font-mono tracking-wide">JOOBQUI <span class="mx-2 opacity-40">/</span> Built with Azu</span>
        <span class="flex items-center gap-1.5"><ShieldCheck class="size-3 text-success" /> Self-hosted licensed deployment</span>
      </footer>
    </div>

    <CommandPalette />
    <Toaster />
  </div>
</template>
