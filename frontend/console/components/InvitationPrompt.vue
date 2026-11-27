<script setup lang="ts">
// Shown to a signed-in person who opened an invitation link (`/ui/?invitation=<token>`): what the invitation is for,
// and a button. Nothing is joined by following the link; the person accepts here, signed in to the invited address.
import { MailCheck } from 'lucide-vue-next'
import { useEnvironment } from '../composables/useEnvironment'
import { consoleError } from '../utils/errors'
const scope = useEnvironment(), route = useRoute(), router = useRouter()
const token = computed(() => typeof route.query.invitation === 'string' ? route.query.invitation : '')
const preview = ref<{ organization: string; role: string; expires_at: string } | null>(null)
const error = ref(''), busy = ref(false), joined = ref('')
async function load() {
  preview.value = null; error.value = ''; joined.value = ''
  if (!token.value || scope.demo.value) return
  try { preview.value = await scope.api('/v1/invitations/preview', { method: 'POST', body: JSON.stringify({ token: token.value }) }) }
  catch (e) { error.value = consoleError(e) }
}
function dismiss() { const { invitation: _used, ...query } = route.query; void router.replace({ query }) }
// After joining: drop the link and read the session again, so the new organization shows in the switcher.
async function finish() { const { invitation: _used, ...query } = route.query; await router.replace({ query }); await scope.initialize(false) }
async function accept() {
  if (busy.value) return
  busy.value = true; error.value = ''
  try {
    const result = await scope.api<{ organization_id: string; organization: string; role: string }>('/v1/invitations/accept', { method: 'POST', body: JSON.stringify({ token: token.value }) })
    // The session is not re-read here: that would redraw the page and lose this message. Closing it reloads the
    // console without the link, and the organization is then in the switcher.
    joined.value = `You joined ${result.organization} as ${result.role}.`
    preview.value = null
  } catch (e) { error.value = consoleError(e) }
  finally { busy.value = false }
}
watch(token, () => { void load() }, { immediate: true })
</script>
<template>
  <section v-if="token && (preview || error || joined)" class="console-panel mb-5 p-5" aria-label="Invitation" data-testid="invitation">
    <template v-if="preview">
      <h2 class="flex items-center gap-2 text-sm font-semibold"><MailCheck class="size-4 console-muted" />You are invited to join {{ preview.organization }}</h2>
      <p class="console-muted mt-2 text-xs">Role: <strong>{{ preview.role }}</strong>. You become a member only if you accept. The invitation expires {{ new Date(preview.expires_at).toLocaleString() }}.</p>
      <div class="mt-4 flex gap-2"><button class="btn btn-primary btn-sm" :disabled="busy" @click="accept">Accept invitation</button><button class="btn btn-ghost btn-sm" :disabled="busy" @click="dismiss">Not now</button></div>
    </template>
    <p v-if="joined" class="text-xs text-success" role="status">{{ joined }} It is now in the organization switcher. <button class="link ml-2" @click="finish">Close</button></p>
    <p v-if="error" class="text-xs text-error" role="alert">{{ error }} <button class="link ml-2" @click="dismiss">Close</button></p>
  </section>
</template>
