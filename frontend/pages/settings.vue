<script setup lang="ts">
useHead({ title: 'Settings · JoobQ Console' })
const ui = useUiStore()
const colorMode = useColorMode()
const { capabilities, supports } = useCapabilities()
const { license } = useSharedIdentity()
const config = useRuntimeConfig().public
const consoleTheme = inject<{ dark: Ref<boolean>; toggle: () => void } | null>('consoleTheme', null)
</script>

<template>
  <PageHeader title="Settings" description="Appearance, the server's configuration and licence, and what the connected server supports." />
  <Card>
    <CardHeader><CardTitle>Appearance</CardTitle></CardHeader>
    <CardContent class="flex items-center justify-between">
      <Label for="theme">Dark theme</Label>
      <Switch id="theme" :model-value="consoleTheme ? consoleTheme.dark.value : colorMode.value === 'dark'" @update:model-value="(v) => consoleTheme ? consoleTheme.toggle() : (colorMode.preference = v ? 'dark' : 'light')" />
    </CardContent>
  </Card>
  <Card v-if="license && !config.controlPlane">
    <CardHeader><CardTitle>License & Entitlements</CardTitle></CardHeader>
    <CardContent class="space-y-2 text-sm">
      <div class="flex flex-wrap items-center gap-2">
        <Badge :variant="license.eligible !== false ? 'success' : 'warning'">{{ license.status ?? 'active' }}</Badge>
        <Badge variant="muted" class="uppercase">{{ license.tier ?? 'starter' }} tier</Badge>
        <Badge v-if="license.source" variant="muted">Source: {{ license.source }}</Badge>
      </div>
      <p class="text-muted-foreground">
        Active user seats: <code class="font-mono">{{ license.active_users ?? 0 }} / {{ (license.max_users ?? 5) === 0 ? '∞' : (license.max_users ?? 5) }}</code>
      </p>
      <p class="text-muted-foreground">
        Single sign-on (OIDC): <code class="font-mono">{{ license.sso_allowed ? 'Enabled' : 'Team / Enterprise tier required' }}</code>
      </p>
      <p v-if="license.paid_until" class="text-muted-foreground">
        Valid until: <code class="font-mono">{{ new Date(license.paid_until).toLocaleDateString() }}</code>
      </p>
    </CardContent>
  </Card>
  <section v-if="!config.controlPlane && capabilities && supports('server_settings')" aria-labelledby="server-h" class="space-y-4">
    <h2 id="server-h" class="text-base font-semibold">Server</h2>
    <ServerSettings />
  </section>
  <section v-if="!config.controlPlane && capabilities && supports('worker_join')" aria-labelledby="workers-h" class="space-y-4">
    <h2 id="workers-h" class="sr-only">Workers</h2>
    <WorkerJoinTokens />
  </section>
  <Card>
    <CardHeader><CardTitle>Connection</CardTitle></CardHeader>
    <CardContent class="space-y-1 text-sm">
      <p>Mode: <Badge :variant="ui.mode === 'mock' ? 'warning' : 'success'">{{ ui.mode }}</Badge></p>
      <p v-if="config.controlPlane" class="text-muted-foreground">Controls use the environment selected in the header and your current organization role.</p>
      <template v-else><p class="text-muted-foreground">API base: <code class="font-mono">{{ config.apiBase || 'same origin' }}/api/v1</code></p>
      <p class="text-muted-foreground">Set <code class="font-mono">NUXT_PUBLIC_MOCK_MODE=false</code> to talk to a real joobqui.</p></template>
    </CardContent>
  </Card>
  <Card v-if="capabilities">
    <CardHeader><CardTitle>Server capabilities</CardTitle></CardHeader>
    <CardContent class="space-y-3">
      <div class="flex flex-wrap gap-1.5"><Badge v-for="(v, k) in capabilities.versions" :key="k" variant="muted">{{ k }} {{ v }}</Badge></div>
      <ul class="grid gap-1.5 sm:grid-cols-2">
        <li v-for="(on, feature) in capabilities.features" :key="feature" class="flex items-center justify-between rounded-md border px-3 py-1.5 text-sm">
          {{ String(feature).replace(/_/g, ' ') }}<StatusBadge :status="on ? 'completed' : 'skipped'" />
        </li>
      </ul>
    </CardContent>
  </Card>
</template>
