<script setup lang="ts">
import { useEnvironment } from '../composables/useEnvironment'
import { consoleError } from '../utils/errors'
const scope = useEnvironment(), route = useRoute()
const target = ref<{ origin: string; callback_uri: string; eligible: boolean } | null>(null), error = ref(''), pending = ref(false)
const request = computed(() => ({ client_id: String(route.query.client_id ?? ''), challenge: String(route.query.challenge ?? ''), state: String(route.query.state ?? ''), redirect_uri: String(route.query.redirect_uri ?? ''), ...(route.query.scope ? { scope: String(route.query.scope), nonce: String(route.query.nonce ?? '') } : {}) }))
async function load() {
  if (scope.demo.value) { error.value = 'Shared login cannot authorize deployments in demo mode.'; return }
  const org = String(route.query.organization_id ?? '')
  try {
    if (scope.organization.value !== org && scope.identity.value?.organizations.some(o => o.id === org)) await scope.switchOrganization(org)
    target.value = await scope.api(`/v1/licensing/authorization?${new URLSearchParams({ client_id: request.value.client_id })}`)
  } catch (e) { error.value = consoleError(e) }
}
async function authorize() {
  if (pending.value || !target.value?.eligible) return
  pending.value = true; error.value = ''
  const generation = scope.generation()
  try {
    const result = await scope.api<{ redirect_uri: string }>('/v1/licensing/authorizations', { method: 'POST', body: JSON.stringify(request.value) })
    if (generation !== scope.generation()) return
    const url = new URL(result.redirect_uri), expected = new URL(target.value.callback_uri)
    if (url.origin !== expected.origin || url.pathname !== expected.pathname || url.protocol !== 'https:') throw new Error('invalid_authorization_request')
    window.location.assign(url.href)
  } catch (e) { if (generation === scope.generation()) error.value = consoleError(e) }
  finally { pending.value = false }
}
onMounted(load)
useHead({ title: 'Authorize self-hosted sign-in · JoobQUI', meta: [{ name: 'referrer', content: 'no-referrer' }] })
</script>
<template><section class="mx-auto mt-10 max-w-lg rounded-xl border border-base-300 bg-base-100 p-7"><h1 class="text-xl font-semibold">Sign in to your self-hosted console</h1><p class="console-muted mt-3 text-sm">Your JoobQUI SaaS identity and organization role will authorize this deployment.</p><p v-if="error" role="alert" class="alert alert-error mt-4 text-xs">{{ error }}</p><div v-if="target" class="mt-5 rounded-lg border border-base-300 bg-base-200 p-4"><p class="text-[10px] uppercase tracking-wide console-muted">Verified redirect destination</p><p class="mt-2 break-all font-mono text-sm">{{ target.origin }}</p><p class="mt-3 text-xs" :class="target.eligible ? 'text-success' : 'text-warning'">{{ target.eligible ? 'Paid self-hosted license active' : 'The licence of this organization is on hold, so servers cannot connect. Contact support.' }}</p></div><div v-else-if="!error" class="skeleton mt-5 h-24" aria-label="Checking deployment" /><button class="btn btn-primary mt-6 w-full" :disabled="pending || !target?.eligible || !!error" @click="authorize">{{ pending ? 'Authorizing…' : 'Continue to self-hosted console' }}</button><NuxtLink to="/" class="btn btn-ghost mt-2 w-full">Cancel</NuxtLink></section></template>
