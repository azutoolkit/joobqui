<script setup lang="ts">
import { useEnvironment } from '../composables/useEnvironment'
import { consoleError } from '../utils/errors'
const scope = useEnvironment()
const emit = defineEmits<{ verified: [] }>()
const mode = ref('forgot'), token = ref(''), email = ref(''), password = ref(''), message = ref(''), error = ref(''), busy = ref(false)
onMounted(() => {
  const url = new URL(window.location.href)
  const action = url.searchParams.get('recovery')
  if (action === 'reset' || action === 'verify') { mode.value = action; token.value = new URLSearchParams(url.hash.slice(1)).get('token') ?? ''; history.replaceState(null, '', url.pathname) }
})
async function submit() {
  error.value = ''; message.value = ''; busy.value = true
  try {
    const path = { forgot: '/auth/password/forgot', reset: '/auth/password/reset', verify: '/auth/email/verify', resend: '/auth/email/resend' }[mode.value]
    if (!path) return
    await scope.api(path, { method: 'POST', body: JSON.stringify(mode.value === 'forgot' || mode.value === 'resend' ? { email: email.value } : { token: token.value, password: password.value }) })
    message.value = mode.value === 'forgot' || mode.value === 'resend' ? 'If this account is eligible, a link has been sent.' : 'Saved. You can now sign in.'
    // A verified email goes straight back to the sign-in form above (the form shows the confirmation).
    if (mode.value === 'verify') { mode.value = 'forgot'; message.value = ''; emit('verified') }
    password.value = ''; token.value = ''
  } catch (e) { error.value = consoleError(e) } finally { busy.value = false }
}
</script>
<template><details class="console-panel mt-4 w-full max-w-md p-6" :open="mode === 'reset' || mode === 'verify'"><summary class="cursor-pointer">Password and email recovery</summary><form class="mt-4 space-y-3" @submit.prevent="submit"><select v-model="mode" aria-label="Recovery action" class="select"><option value="forgot">Forgot password</option><option value="resend">Resend verification email</option><option v-if="token" value="reset">Choose a new password</option><option v-if="token" value="verify">Verify email</option></select><input v-if="mode === 'forgot' || mode === 'resend'" v-model="email" aria-label="Account email" type="email" autocomplete="email" class="input w-full" required maxlength="254" /><input v-if="mode === 'reset'" v-model="password" aria-label="New password" type="password" autocomplete="new-password" class="input w-full" required minlength="12" maxlength="72" /><p v-if="message" role="status">{{ message }}</p><p v-if="error" class="alert alert-error" role="alert">{{ error }}</p><button class="btn btn-primary" :disabled="busy">Continue</button></form></details></template>
