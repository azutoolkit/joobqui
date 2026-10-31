<script setup lang="ts">
useHead({ title: 'Settings · JoobQ Console' })
const ui = useUiStore()
const colorMode = useColorMode()
const { capabilities } = useCapabilities()
const config = useRuntimeConfig().public
const consoleTheme = inject<{ dark: Ref<boolean>; toggle: () => void } | null>('consoleTheme', null)
</script>

<template>
  <PageHeader title="Settings" description="Appearance and what the connected server supports." />
  <Card>
    <CardHeader><CardTitle>Appearance</CardTitle></CardHeader>
    <CardContent class="flex items-center justify-between">
      <Label for="theme">Dark theme</Label>
      <Switch id="theme" :model-value="consoleTheme ? consoleTheme.dark.value : colorMode.value === 'dark'" @update:model-value="(v) => consoleTheme ? consoleTheme.toggle() : (colorMode.preference = v ? 'dark' : 'light')" />
    </CardContent>
  </Card>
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
