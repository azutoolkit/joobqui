<script setup lang="ts">
import { ChevronsLeft, ChevronsRight, Cpu, FlaskConical, Layers, LogOut, Menu, Moon, Search, Sun, Users, X } from 'lucide-vue-next'

const ui = useUiStore()
const workers = useWorkerStore()
const ns = useNamespaceFilter()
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
const toggleTheme = () => (colorMode.preference = colorMode.value === 'dark' ? 'light' : 'dark')
</script>

<template>
  <div class="flex min-h-dvh">
    <a href="#main" class="sr-only z-[60] rounded-md bg-primary px-3 py-2 text-primary-foreground focus:not-sr-only focus:fixed focus:left-3 focus:top-3">Skip to content</a>

    <aside class="app-glass sticky top-0 hidden h-dvh shrink-0 flex-col border-r transition-[width] duration-200 md:flex" :class="ui.sidebarCollapsed ? 'w-16' : 'w-56'">
      <div class="flex h-14 items-center gap-2 border-b px-4">
        <span class="grid size-7 shrink-0 place-items-center rounded-md bg-primary font-mono text-sm font-bold text-primary-foreground" aria-hidden="true">J</span>
        <span v-if="!ui.sidebarCollapsed" class="font-semibold tracking-tight">JoobQ</span>
      </div>
      <NavLinks :collapsed="ui.sidebarCollapsed" class="flex-1" />
      <Button variant="ghost" size="sm" class="m-2 justify-start" :aria-label="ui.sidebarCollapsed ? 'Expand sidebar' : 'Collapse sidebar'" @click="ui.sidebarCollapsed = !ui.sidebarCollapsed">
        <component :is="ui.sidebarCollapsed ? ChevronsRight : ChevronsLeft" />
        <span v-if="!ui.sidebarCollapsed">Collapse</span>
      </Button>
    </aside>

    <div class="flex min-w-0 flex-1 flex-col">
      <div v-if="ui.mode === 'mock'" class="flex items-center justify-center gap-2 bg-warning/15 px-4 py-1.5 text-xs text-foreground" role="note">
        <FlaskConical class="size-3.5 text-warning" aria-hidden="true" />
        Mock mode: all data is synthetic and nothing here touches a real queue.
      </div>

      <header class="app-glass sticky top-0 z-30 flex min-h-14 flex-wrap items-center gap-2 border-b px-4 py-2">
        <Sheet v-model:open="mobileNav">
          <SheetTrigger as-child>
            <Button variant="ghost" size="icon" class="md:hidden" aria-label="Open navigation"><Menu /></Button>
          </SheetTrigger>
          <SheetContent side="left" class="p-0">
            <SheetTitle class="sr-only">Navigation</SheetTitle>
            <div class="flex h-14 items-center gap-2 border-b px-4 font-semibold">JoobQ</div>
            <NavLinks @navigate="mobileNav = false" />
          </SheetContent>
        </Sheet>

        <Button variant="outline" size="sm" class="min-w-0 max-w-xs flex-1 justify-start text-muted-foreground sm:w-56 sm:flex-none" aria-label="Open command palette" @click="ui.commandOpen = true">
          <Search /> <span class="truncate">Search or run a command…</span>
          <kbd class="ml-auto hidden rounded border bg-muted px-1.5 font-mono text-[10px] sm:inline">⌘K</kbd>
        </Button>

        <div class="flex flex-wrap items-center gap-1.5" role="group" aria-label="Global team and worker filter">
          <Select :model-value="ns.selectedTeam.value || 'all'" @update:model-value="(v) => ns.setTeam(v === 'all' ? '' : String(v))">
            <SelectTrigger class="h-8 w-44 font-mono text-xs" aria-label="Filter all screens by team" data-testid="global-team-filter">
              <Users class="mr-1.5 size-3.5 shrink-0 text-muted-foreground" />
              <SelectValue placeholder="All teams" />
            </SelectTrigger>
            <SelectContent>
              <SelectItem value="all">All teams ({{ ns.teams.value.length }})</SelectItem>
              <SelectItem v-for="t in ns.teams.value" :key="t.name" :value="t.name">
                {{ t.name }} ({{ t.workerCount }})
              </SelectItem>
            </SelectContent>
          </Select>

          <Select :model-value="ns.selectedWorker.value || 'all'" @update:model-value="(v) => ns.setWorker(v === 'all' ? '' : String(v))">
            <SelectTrigger class="h-8 w-52 font-mono text-xs" aria-label="Filter all screens by worker" data-testid="global-worker-filter">
              <Cpu class="mr-1.5 size-3.5 shrink-0 text-muted-foreground" />
              <SelectValue placeholder="All workers" />
            </SelectTrigger>
            <SelectContent>
              <SelectItem value="all">All workers ({{ ns.workers.value.length }})</SelectItem>
              <SelectItem v-for="w in ns.workers.value" :key="w.id" :value="w.id">
                {{ w.id }} · {{ w.service }}
              </SelectItem>
            </SelectContent>
          </Select>

          <Select v-if="ns.services.value.length > 1" :model-value="ns.selectedService.value || 'all'" @update:model-value="(v) => ns.setService(v === 'all' ? '' : String(v))">
            <SelectTrigger class="hidden h-8 w-48 font-mono text-xs xl:flex" aria-label="Filter all screens by service" data-testid="global-service-filter">
              <Layers class="mr-1.5 size-3.5 shrink-0 text-muted-foreground" />
              <SelectValue placeholder="All services" />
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
            class="h-8 px-2 text-xs text-muted-foreground hover:text-foreground"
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
          <Button v-if="ui.mode === 'live'" variant="ghost" size="icon" aria-label="Sign out" title="Sign out" @click="signOut"><LogOut /></Button>
          <Button variant="ghost" size="icon" aria-label="Toggle theme" @click="toggleTheme">
            <ClientOnly><Sun v-if="colorMode.value === 'dark'" /><Moon v-else /><template #fallback><Moon /></template></ClientOnly>
          </Button>
        </div>
      </header>

      <div
        v-if="ns.isFiltered.value"
        class="flex flex-wrap items-center justify-between gap-2 border-b bg-primary/5 px-4 py-1.5 text-xs"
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

      <main id="main" class="mx-auto w-full max-w-[1400px] flex-1 space-y-6 p-4 md:p-6" tabindex="-1">
        <slot />
      </main>
    </div>

    <CommandPalette />
    <Toaster />
  </div>
</template>
