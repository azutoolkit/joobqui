<script setup lang="ts">
import { useEnvironment } from '../composables/useEnvironment'
import { consoleError } from '../utils/errors'
const emit = defineEmits<{ completed: [] }>()
const scope = useEnvironment()
const status = ref<{ enabled: boolean; required: boolean; recovery_codes: number } | null>(null)
const setup = ref<{ secret: string; uri: string } | null>(null)
const codes = ref<string[]>([]), code = ref(''), password = ref(''), error = ref(''), busy = ref(false), copied = ref(false)
async function copyCodes() { try { await navigator.clipboard.writeText(codes.value.join('\n')); copied.value = true } catch { copied.value = false } }
async function refresh() { status.value = await scope.api('/auth/mfa') }
onMounted(() => { if (!scope.demo.value) refresh().catch(e => { error.value = consoleError(e) }) })
async function action(name: string) {
  busy.value = true; error.value = ''
  try {
    const result = await scope.api<{ secret: string; uri: string; recovery_codes: string[] }>(`/auth/mfa/${name}`, { method: 'POST', body: JSON.stringify({ code: code.value, password: password.value }) })
    if (name === 'setup') setup.value = result
    if (result.recovery_codes) { codes.value = result.recovery_codes; setup.value = null }
    if (name === 'disable') { await scope.logout(); return }
    await refresh()
  } catch (e) { error.value = consoleError(e) } finally { code.value = ''; password.value = ''; busy.value = false }
}
</script>
<template>
  <section class="console-panel p-5 space-y-4">
    <h2 class="font-semibold">Two-factor authentication</h2>
    <p v-if="error" class="alert alert-error" role="alert">{{ error }}</p>
    <template v-if="codes.length"><p>Save these recovery codes in a safe place. Each works once.</p><pre class="console-secret" data-testid="recovery-codes">{{ codes.join('\n') }}</pre><div class="flex flex-wrap items-center gap-2"><button class="btn btn-primary" @click="codes = []; copied = false; emit('completed')">I saved my codes</button><button class="btn" type="button" @click="copyCodes">Copy codes</button><span class="text-xs" role="status">{{ copied ? 'Copied.' : '' }}</span></div></template>
    <template v-else-if="status">
      <p>{{ status.enabled ? `Enabled · ${status.recovery_codes} recovery codes remaining` : 'Add an authenticator app to protect your account.' }}</p>
      <button v-if="!status.enabled && !setup" class="btn btn-primary" :disabled="busy" @click="action('setup')">Set up authenticator</button>
      <template v-if="setup"><p>Enter this setup key in your authenticator app, then enter its six-digit code.</p><code class="console-secret block">{{ setup.secret }}</code></template>
      <form v-if="setup || status.enabled" class="space-y-3" @submit.prevent="action(setup ? 'enable' : 'recovery-codes')"><label class="fieldset"><span class="fieldset-legend">Authenticator or recovery code</span><input v-model="code" class="input" autocomplete="one-time-code" required maxlength="100" /></label><button class="btn btn-primary" :disabled="busy">{{ setup ? 'Enable two-factor authentication' : 'Replace recovery codes' }}</button><template v-if="status.enabled && !status.required"><label class="fieldset"><span class="fieldset-legend">Current password (to disable)</span><input v-model="password" type="password" class="input" autocomplete="current-password" maxlength="72" /></label><button type="button" class="btn btn-outline" :disabled="busy || !password || !code" @click="action('disable')">Disable and sign out</button></template></form>
    </template>
  </section>
</template>
