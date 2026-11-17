<script setup lang="ts">
import { useEnvironment } from '../composables/useEnvironment'
import { consoleError } from '../utils/errors'
// A self-hosted server that wants to connect shows its admin a short code (and a link here with the code filled in).
// The admin looks the code up, sees what the server declared and where the request came from, and approves (the server
// then connects to this organization when it next polls) or denies it. Only approve a code your own server shows you:
// approving a code someone sent you connects *their* server to your organization.
interface DeviceRequest { user_code: string; origin: string; name: string; software_version: string; client_ip: string | null; expires_at: string; reconnect: boolean; reconnect_name: string | null; eligible: boolean; disabled: boolean }
const scope = useEnvironment(), route = useRoute()
const code = ref(String(route.query.user_code ?? '').toUpperCase().slice(0, 12))
const target = ref<DeviceRequest | null>(null)
const error = ref(''), pending = ref(false), outcome = ref<'approved' | 'denied' | null>(null)
const organizationName = computed(() => scope.identity.value?.organizations.find(o => o.id === scope.organization.value)?.name ?? '')
const canAdmin = computed(() => scope.identity.value?.role === 'admin' && !scope.identity.value.environment_id)
const normalized = computed(() => code.value.toUpperCase().replace(/[^A-Z0-9]/g, ''))
async function lookUp() {
  if (scope.demo.value) { error.value = 'Servers cannot be connected in demo mode.'; return }
  if (normalized.value.length !== 8) { error.value = 'Enter the 8-character code your server shows.'; return }
  error.value = ''; target.value = null; outcome.value = null; pending.value = true
  const generation = scope.generation()
  try {
    // POST, so the code never lands in an access log or the browser history.
    const result = await scope.api<DeviceRequest>('/v1/licensing/device/lookup', { method: 'POST', body: JSON.stringify({ user_code: normalized.value }) })
    if (generation === scope.generation()) target.value = result
  } catch (e) { if (generation === scope.generation()) error.value = consoleError(e) }
  finally { pending.value = false }
}
async function decide(approve: boolean) {
  if (pending.value || !target.value) return
  if (approve && (!target.value.eligible || target.value.disabled)) return
  pending.value = true; error.value = ''
  const generation = scope.generation()
  try {
    await scope.api(`/v1/licensing/device/${approve ? 'approve' : 'deny'}`, { method: 'POST', body: JSON.stringify({ user_code: target.value.user_code }) })
    if (generation === scope.generation()) outcome.value = approve ? 'approved' : 'denied'
  } catch (e) { if (generation === scope.generation()) error.value = consoleError(e) }
  finally { pending.value = false }
}
onMounted(() => { if (normalized.value.length === 8) void lookUp() })
// Another organization in the sidebar: what was looked up was for the previous one.
watch(() => scope.organization.value, () => { target.value = null; outcome.value = null; if (normalized.value.length === 8) void lookUp() })
useHead({ title: 'Connect a self-hosted server · JoobQUI', meta: [{ name: 'referrer', content: 'no-referrer' }] })
</script>
<template>
  <section class="mx-auto mt-10 max-w-lg rounded-xl border border-base-300 bg-base-100 p-7">
    <h1 class="text-xl font-semibold">Connect a self-hosted server</h1>
    <p class="alert alert-warning mt-4 text-xs" role="note" data-testid="phishing-warning"><span><strong>Only approve a code your own server is showing you.</strong> Approving a code that someone sent you, or that appeared in a message or a link you did not expect, connects their server to your organization and lets it use your licence.</span></p>
    <p v-if="!canAdmin" class="alert alert-error mt-4 text-xs" role="alert">Only an organization admin, signed in themselves, can connect a server.</p>
    <form v-if="!outcome" class="mt-5 flex gap-2" @submit.prevent="lookUp">
      <label class="sr-only" for="user-code">Code from your server</label>
      <input id="user-code" v-model="code" class="input input-bordered w-full font-mono uppercase tracking-widest" autocomplete="off" spellcheck="false" placeholder="XXXX-XXXX" maxlength="12" :disabled="pending" />
      <button class="btn btn-outline" type="submit" :disabled="pending || !canAdmin">Look up</button>
    </form>
    <p v-if="error" role="alert" class="alert alert-error mt-4 text-xs">{{ error }}</p>
    <div v-if="target && !outcome" class="mt-5 space-y-3 rounded-lg border border-base-300 bg-base-200 p-4" data-testid="device-request">
      <dl class="grid grid-cols-[auto,1fr] gap-x-4 gap-y-2 text-xs">
        <dt class="console-muted">Server name</dt><dd class="break-all">{{ target.name || '(no name given)' }}</dd>
        <dt class="console-muted">Declared address</dt><dd class="break-all font-mono">{{ target.origin }}</dd>
        <dt class="console-muted">Requested from</dt><dd class="font-mono">{{ target.client_ip || 'not available' }}</dd>
        <dt class="console-muted">Software version</dt><dd class="font-mono">{{ target.software_version || 'unknown' }}</dd>
        <dt class="console-muted">Organization</dt><dd><strong>{{ organizationName || 'this organization' }}</strong> <span class="console-muted">(switch it in the sidebar if this is not the right one)</span></dd>
        <dt class="console-muted">Code expires</dt><dd>{{ new Date(target.expires_at).toLocaleTimeString() }}</dd>
      </dl>
      <p class="text-xs console-muted">The name and address are what the server says about itself. Check that the address and the network it asked from are yours.</p>
      <p class="text-xs" :class="target.eligible ? 'text-success' : 'text-warning'">{{ target.eligible ? 'Paid self-hosted license active' : 'This organization needs an active paid self-hosted license.' }}</p>
      <p v-if="target.disabled" class="alert alert-error text-xs" role="alert">The JoobQ team disabled this organization's server at this address. It cannot be connected again; contact support.</p>
      <p v-else-if="target.reconnect" class="alert alert-warning text-xs" role="status"><span>This replaces <strong>{{ target.reconnect_name || 'the server' }}</strong>, a server already running at this address: once the new server has finished connecting it gets new credentials, and the running server stops being licensed. Approve only a code your own server shows you. A server with a different key is refused: disable the old server on the licensing page first.</span></p>
      <div class="flex gap-2 pt-1">
        <button class="btn btn-primary flex-1" :disabled="pending || !target.eligible || target.disabled || !canAdmin" @click="decide(true)">{{ pending ? 'Working…' : target.reconnect ? 'Approve and reconnect' : 'Approve' }}</button>
        <button class="btn btn-outline btn-error flex-1" :disabled="pending || !canAdmin" @click="decide(false)">Deny</button>
      </div>
    </div>
    <div v-if="outcome" class="mt-5 rounded-lg border p-4 text-sm" :class="outcome === 'approved' ? 'border-success/40' : 'border-warning/40'" role="status" data-testid="device-outcome">
      <p v-if="outcome === 'approved'">Approved. The server connects within a few seconds and fetches its licence; it then shows up on the <NuxtLink to="/licensing" class="link">licensing page</NuxtLink>. Every admin of this organization gets an email about it.</p>
      <p v-else>Denied. The server is told the code was refused. If you did not expect this code, someone may be trying to connect a server to your organization.</p>
    </div>
    <NuxtLink to="/licensing" class="btn btn-ghost mt-4 w-full">{{ outcome ? 'Back to licensing' : 'Cancel' }}</NuxtLink>
  </section>
</template>
