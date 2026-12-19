<script setup lang="ts">
import { Archive, Bell, Cpu, GitBranch, KeyRound, LogIn, Mail, Palette, Plug, Radio, ShieldCheck, SlidersHorizontal, Server } from 'lucide-vue-next'
import { activeTab, type SettingsTab } from '~/utils/settings'

/** The self-hosted server's settings, one category at a time, chosen in the navigation on the left. */
useHead({ title: 'Settings · JoobQ Console' })
const colorMode = useColorMode()
const { capabilities, supports } = useCapabilities()
const { isAdmin } = useRole()
const route = useRoute()
const router = useRouter()

const ICONS: Record<string, unknown> = {
  connections: Plug, access: KeyRound, sign_in: LogIn, mail: Mail, security: ShieldCheck, retention: Archive, workflows: GitBranch, alerts: Bell, audit: Radio, runtime: Cpu,
}
// Server settings are the admin's, as the Access and Audit pages are.
const server = computed(() => !!capabilities.value && supports('server_settings') && isAdmin.value)
const workers = computed(() => !!capabilities.value && supports('worker_join'))
const groups = ref<{ id: string; label: string; dirty: number }[]>([])

// The server's groups come first, so an admin lands on the first of them (Connections): the page opens on the server's
// configuration, with its "Restart to apply" notice in view. Anyone else lands on the first tab they have.
const tabs = computed<SettingsTab[]>(() => [
  ...(server.value ? groups.value.map((g) => ({ ...g, section: 'Server', icon: ICONS[g.id] ?? SlidersHorizontal })) : []),
  ...(workers.value ? [{ id: 'workers', label: 'Workers', section: 'Instance', icon: Server }] : []),
  { id: 'appearance', label: 'Appearance', section: 'Console', icon: Palette },
])
// The groups arrive with the first answer of the settings request: until then a tab that is not listed may be one of them.
const groupsPending = computed(() => server.value && groups.value.length === 0)
const active = computed({
  get: () => activeTab(tabs.value, typeof route.query.tab === 'string' ? route.query.tab : null, groupsPending.value),
  set: (id: string) => router.replace({ query: { ...route.query, tab: id } }),
})
const listed = computed(() => tabs.value.some((t) => t.id === active.value))
const title = computed(() => tabs.value.find((t) => t.id === active.value)?.label ?? 'Settings')
</script>

<template>
  <PageHeader title="Settings" description="This server's configuration, by category." />
  <div class="grid grid-cols-1 gap-4 lg:grid-cols-[13rem_minmax(0,1fr)] lg:gap-6">
    <SettingsNav v-model="active" :tabs="tabs" />
    <section :id="`settings-panel-${active}`" role="tabpanel" :aria-labelledby="listed ? `settings-tab-${active}` : undefined" :aria-label="title" class="min-w-0 space-y-4" tabindex="0">
      <ServerSettings v-if="server" v-show="active !== 'workers' && active !== 'appearance'" :section="active" @groups="(g) => (groups = g)" />
      <WorkerJoinTokens v-if="workers && active === 'workers'" />
      <Card v-if="active === 'appearance'" data-testid="settings-appearance">
        <CardHeader class="space-y-1">
          <CardTitle>Appearance</CardTitle>
          <p class="text-xs text-muted-foreground">Kept in this browser only.</p>
        </CardHeader>
        <CardContent class="flex items-center justify-between">
          <Label for="theme">Dark theme</Label>
          <Switch id="theme" :model-value="colorMode.value === 'dark'" @update:model-value="(v) => (colorMode.preference = v ? 'dark' : 'light')" />
        </CardContent>
      </Card>
    </section>
  </div>
</template>
