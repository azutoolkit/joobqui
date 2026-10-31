<script setup lang="ts">
import { ChevronsLeft, ChevronsRight, FlaskConical, LogOut, Menu, Moon, Search, Sun } from 'lucide-vue-next'

const ui = useUiStore()
const { role } = useRole()
const colorMode = useColorMode()
const mobileNav = ref(false)
const router = useRouter()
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

      <header class="app-glass sticky top-0 z-30 flex h-14 items-center gap-3 border-b px-4">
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

        <Button variant="outline" size="sm" class="min-w-0 max-w-xs flex-1 justify-start text-muted-foreground sm:w-64 sm:flex-none" aria-label="Open command palette" @click="ui.commandOpen = true">
          <Search /> <span class="truncate">Search or run a command…</span>
          <kbd class="ml-auto hidden rounded border bg-muted px-1.5 font-mono text-[10px] sm:inline">⌘K</kbd>
        </Button>

        <div class="ml-auto flex shrink-0 items-center gap-1 sm:gap-2">
          <ConnectionPill />
          <Badge v-if="role" :variant="role === 'viewer' ? 'muted' : role === 'admin' ? 'active' : 'secondary'" data-testid="role-badge" :title="`Signed in as ${role}`">{{ role }}</Badge>
          <Button v-if="ui.mode === 'live'" variant="ghost" size="icon" aria-label="Sign out" title="Sign out" @click="signOut"><LogOut /></Button>
          <Button variant="ghost" size="icon" aria-label="Toggle theme" @click="toggleTheme">
            <ClientOnly><Sun v-if="colorMode.value === 'dark'" /><Moon v-else /><template #fallback><Moon /></template></ClientOnly>
          </Button>
        </div>
      </header>

      <main id="main" class="mx-auto w-full max-w-[1400px] flex-1 space-y-6 p-4 md:p-6" tabindex="-1">
        <slot />
      </main>
    </div>

    <CommandPalette />
    <Toaster />
  </div>
</template>
