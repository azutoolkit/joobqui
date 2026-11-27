<script setup lang="ts">
import { useEnvironment } from '../composables/useEnvironment'
import { consoleError } from '../utils/errors'
const scope = useEnvironment()
const clients = ref<{ id: string; name: string; scopes: string; revoked_at: string | null }[]>([])
const name = ref(''), scopes = ref('console:read'), error = ref(''), secret = ref(''), busy = ref(false)
async function refresh() { clients.value = (await scope.api<{ clients: typeof clients.value }>('/v1/tenant/security/clients')).clients }
watch(scope.organization, () => { secret.value = ''; void refresh().catch(e => { error.value = consoleError(e) }) })
onMounted(() => { void refresh().catch(e => { error.value = consoleError(e) }) })
async function act(id?: string, revoke = false) {
  busy.value = true; error.value = ''; secret.value = ''
  try {
    const response = await scope.api<{ client_id?: string; client_secret?: string }>(`/v1/tenant/security/clients${id ? `/${id}${revoke ? '' : '/rotate'}` : ''}`, { method: revoke ? 'DELETE' : 'POST', body: JSON.stringify(id ? {} : { name: name.value, scopes: scopes.value }) })
    if (response.client_secret) secret.value = `Client ID: ${response.client_id}\nClient secret: ${response.client_secret}`
    name.value = ''; await refresh()
  } catch (e) { error.value = consoleError(e) } finally { busy.value = false }
}
</script>
<template>
  <section class="console-panel p-5 space-y-4"><h1 class="text-xl font-semibold">Automation clients</h1><p>Clients request five-minute access tokens. Permissions follow the owner’s current organization role.</p><p v-if="error" class="alert alert-error" role="alert">{{ error }}</p><section v-if="secret" class="alert"><div><p>Save this secret now. It is only shown once.</p><pre class="whitespace-pre-wrap break-all select-all">{{ secret }}</pre><button class="btn btn-sm mt-3" @click="secret = ''">Dismiss</button></div></section><form class="flex flex-wrap gap-3" @submit.prevent="act()"><input v-model="name" aria-label="Client name" class="input" placeholder="Client name" required maxlength="100" /><select v-model="scopes" aria-label="Client scopes" class="select"><option value="console:read">Read</option><option value="console:read console:write">Read and operate</option></select><button class="btn btn-primary" :disabled="busy">Create client</button></form><table class="table"><thead><tr><th>Name</th><th>Scopes</th><th>Actions</th></tr></thead><tbody><tr v-for="client in clients" :key="client.id"><td>{{ client.name }}<small class="block font-mono">{{ client.id }}</small></td><td>{{ client.scopes }}</td><td v-if="client.revoked_at">Revoked</td><td v-else><div class="flex gap-2"><button class="btn btn-sm" :disabled="busy" @click="act(client.id)">Rotate secret</button><button class="btn btn-sm btn-outline" :disabled="busy" @click="act(client.id, true)">Revoke</button></div></td></tr></tbody></table></section>
</template>
