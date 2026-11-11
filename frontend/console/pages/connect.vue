<script setup lang="ts">
import { useEnvironment } from '../composables/useEnvironment'
import { consoleError } from '../utils/errors'
// A self-hosted server that has no licence sends its admin here ("Sign in with JoobQ"). Confirming registers the
// server as a deployment of the current organization (or reconnects the one already at that address) and sends the
// browser back to the server with a one-time code; the server fetches its licence key with it.
const scope = useEnvironment(), route = useRoute()
const target = ref<{ origin: string; eligible: boolean; reconnect: boolean; callback_uri: string } | null>(null)
const error = ref(''), pending = ref(false)
// Who is connecting it, and to which organization, so a person signed in to the wrong one notices before confirming.
const organizationName = computed(() => scope.identity.value?.organizations.find(o => o.id === scope.organization.value)?.name ?? '')
const request = computed(() => ({ origin: String(route.query.origin ?? ''), name: String(route.query.name ?? '').slice(0, 100), challenge: String(route.query.challenge ?? ''), state: String(route.query.state ?? '') }))
async function load() {
  if (scope.demo.value) { error.value = 'Servers cannot be connected in demo mode.'; return }
  error.value = ''; target.value = null
  try {
    target.value = await scope.api(`/v1/licensing/enrollment?${new URLSearchParams({ origin: request.value.origin })}`)
  } catch (e) { error.value = consoleError(e) }
}
async function connect() {
  if (pending.value || !target.value?.eligible) return
  pending.value = true; error.value = ''
  const generation = scope.generation()
  try {
    const result = await scope.api<{ redirect_uri: string }>('/v1/licensing/enrollments', { method: 'POST', body: JSON.stringify(request.value) })
    if (generation !== scope.generation()) return
    const url = new URL(result.redirect_uri), expected = new URL(target.value.callback_uri)
    if (url.origin !== expected.origin || url.pathname !== expected.pathname || url.protocol !== 'https:') throw new Error('invalid_enrollment_request')
    window.location.assign(url.href)
  } catch (e) { if (generation === scope.generation()) error.value = consoleError(e) }
  finally { pending.value = false }
}
onMounted(load)
watch(() => scope.organization.value, () => void load())
useHead({ title: 'Connect a self-hosted server · JoobQUI', meta: [{ name: 'referrer', content: 'no-referrer' }] })
</script>
<template>
  <section class="mx-auto mt-10 max-w-lg rounded-xl border border-base-300 bg-base-100 p-7">
    <h1 class="text-xl font-semibold">Connect a self-hosted server</h1>
    <p class="console-muted mt-3 text-sm">The server below asked to run under this organization's self-hosted licence. Only continue if you started this from your own server.</p>
    <p v-if="error" role="alert" class="alert alert-error mt-4 text-xs">{{ error }}</p>
    <div v-if="target" class="mt-5 rounded-lg border border-base-300 bg-base-200 p-4">
      <p class="text-[10px] uppercase tracking-wide console-muted">Server address</p>
      <p class="mt-2 break-all font-mono text-sm">{{ target.origin }}</p>
      <p v-if="request.name" class="mt-1 text-xs console-muted">{{ request.name }}</p>
      <p v-if="organizationName" class="mt-3 text-xs">Organization: <strong>{{ organizationName }}</strong> (switch it in the sidebar if this is not the right one)</p>
      <p class="mt-3 text-xs" :class="target.eligible ? 'text-success' : 'text-warning'">{{ target.eligible ? 'Licence active: this server can connect' : "The licence of this organization is on hold, so servers cannot connect. Contact support." }}</p>
      <p v-if="target.reconnect" class="alert alert-warning mt-3 text-xs" role="status">This organization already has a server connected at this address. Once this server has finished connecting it gets new credentials, and the server running there now stops being licensed.</p>
    </div>
    <div v-else-if="!error" class="skeleton mt-5 h-24" aria-label="Checking server" />
    <button class="btn btn-primary mt-6 w-full" :disabled="pending || !target?.eligible || !!error" @click="connect">{{ pending ? 'Connecting…' : target?.reconnect ? 'Reconnect this server' : 'Connect this server' }}</button>
    <NuxtLink to="/" class="btn btn-ghost mt-2 w-full">Cancel</NuxtLink>
  </section>
</template>
