<script setup lang="ts">
import { Archive, Bell, Cpu, GitBranch, KeyRound, LogIn, Mail, Palette, Plug, Radio, ScrollText, ShieldCheck, SlidersHorizontal, Server } from 'lucide-vue-next'
import { activeTab, type SettingsTab } from '~/utils/settings'

/** The self-hosted server's settings, one category at a time, chosen in the navigation on the left. */
useHead({ title: 'Settings · JoobQ Console' })
const colorMode = useColorMode()
const { capabilities, supports } = useCapabilities()
const { isAdmin } = useRole()
const route = useRoute()
const router = useRouter()
const consoleTheme = inject<{ dark: Ref<boolean>; toggle: () => void } | null>('consoleTheme', null)

const ICONS: Record<string, unknown> = {
  connections: Plug, access: KeyRound, sign_in: LogIn, mail: Mail, security: ShieldCheck, retention: Archive, workflows: GitBranch, alerts: Bell, audit: Radio, runtime: Cpu,
}
// Server settings and the licence are the admin's, as the Access and Audit pages are.
const server = computed(() => !!capabilities.value && supports('server_settings') && isAdmin.value)
const workers = computed(() => !!capabilities.value && supports('worker_join'))
const groups = ref<{ id: string; label: string; dirty: number }[]>([])

const tabs = computed<SettingsTab[]>(() => [
  ...(server.value ? [{ id: 'licence', label: 'Licence', section: 'Instance', icon: ScrollText }] : []),
  ...(workers.value ? [{ id: 'workers', label: 'Workers', section: 'Instance', icon: Server }] : []),
  ...(server.value ? groups.value.map((g) => ({ ...g, section: 'Server', icon: ICONS[g.id] ?? SlidersHorizontal })) : []),
  { id: 'appearance', label: 'Appearance', section: 'Console', icon: Palette },
])
const active = computed({
  get: () => activeTab(tabs.value, typeof route.query.tab === 'string' ? route.query.tab : null),
  set: (id: string) => router.replace({ query: { ...route.query, tab: id } }),
})
const title = computed(() => tabs.value.find((t) => t.id === active.value)?.label ?? 'Settings')
</script>

<template>
  <PageHeader title="Settings" description="This server's configuration, by category." />
  <div class="grid grid-cols-1 gap-4 lg:grid-cols-[13rem_minmax(0,1fr)] lg:gap-6">
    <SettingsNav v-model="active" :tabs="tabs" />
    <section :id="`settings-panel-${active}`" role="tabpanel" :aria-labelledby="`settings-tab-${active}`" :aria-label="title" class="min-w-0 space-y-4" tabindex="0">
      <ServerSettings v-if="server" v-show="active !== 'workers' && active !== 'appearance'" :section="active" @groups="(g) => (groups = g)" />
      <WorkerJoinTokens v-if="workers && active === 'workers'" />
      <Card v-if="active === 'appearance'" data-testid="settings-appearance">
        <CardHeader class="space-y-1">
          <CardTitle>Appearance</CardTitle>
          <p class="text-xs text-muted-foreground">Kept in this browser only.</p>
        </CardHeader>
        <CardContent class="flex items-center justify-between">
          <Label for="theme">Dark theme</Label>
          <Switch id="theme" :model-value="consoleTheme ? consoleTheme.dark.value : colorMode.value === 'dark'" @update:model-value="(v) => consoleTheme ? consoleTheme.toggle() : (colorMode.preference = v ? 'dark' : 'light')" />
        </CardContent>
      </Card>
    </section>
  </div>
</template>
