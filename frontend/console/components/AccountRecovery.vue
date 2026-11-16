<script setup lang="ts">
import { useEnvironment } from '../composables/useEnvironment'
import { consoleError } from '../utils/errors'
const scope = useEnvironment()
const emit = defineEmits<{ verified: [] }>()
type Request = 'forgot' | 'resend'
// A mailed link carries one purpose: the panel then offers only that action (a verify link asks for the sign-up password).
const link = ref<'reset' | 'verify' | null>(null)
const mode = ref<Request>('forgot'), token = ref(''), email = ref(''), password = ref(''), message = ref(''), error = ref(''), busy = ref(false)

onMounted(() => {
  const url = new URL(window.location.href)
  const action = url.searchParams.get('recovery')
  const found = new URLSearchParams(url.hash.slice(1)).get('token') ?? ''
  if ((action === 'reset' || action === 'verify') && found) {
    link.value = action; token.value = found
    history.replaceState(null, '', url.pathname)
  }
})

async function run(fn: () => Promise<void>) {
  error.value = ''; message.value = ''; busy.value = true
  try { await fn() } catch (e) { error.value = consoleError(e) } finally { busy.value = false }
}

function post(path: string, body: Record<string, string>) {
  return scope.api(path, { method: 'POST', body: JSON.stringify(body) })
}

// The answer is the same whether or not the address has an account, so the message says what happens in each case.
const sentNotice: Record<Request, (address: string) => string> = {
  forgot: address => `If ${address} belongs to an account, a password reset link is on its way. It expires in 30 minutes. Nothing within a few minutes? Check your spam folder, or the address has no account here.`,
  resend: address => `If ${address} belongs to an account that is not verified yet, a new verification link is on its way. Already verified? Sign in instead.`,
}

function request() {
  return run(async () => {
    const address = email.value.trim()
    await post(mode.value === 'forgot' ? '/auth/password/forgot' : '/auth/email/resend', { email: address })
    message.value = sentNotice[mode.value](address)
  })
}

function verify() {
  return run(async () => {
    await post('/auth/email/verify', { token: token.value, password: password.value })
    token.value = ''; password.value = ''; link.value = null
    emit('verified')
  })
}

function reset() {
  return run(async () => {
    await post('/auth/password/reset', { token: token.value, password: password.value })
    token.value = ''; password.value = ''; link.value = null
    message.value = 'Your password is changed and your email is verified. Sign in with the new password.'
  })
}

// After a failed link, the panel goes back to asking for a new one.
function requestAnother() { link.value = null; token.value = ''; error.value = ''; mode.value = 'forgot' }
</script>

<template>
  <details class="console-panel mt-4 w-full max-w-md p-6" :open="link !== null || message !== ''">
    <summary class="cursor-pointer">Password and email recovery</summary>
    <form v-if="link === 'reset'" class="mt-4 space-y-3" @submit.prevent="reset">
      <p class="text-sm">Choose a new password for your account.</p>
      <input v-model="password" aria-label="New password" type="password" autocomplete="new-password" class="input w-full" required minlength="12" maxlength="72" />
      <p v-if="error" class="alert alert-error" role="alert">{{ error }}</p>
      <button class="btn btn-primary" :disabled="busy">Set new password</button>
      <button v-if="error" type="button" class="btn btn-ghost" @click="requestAnother">Request a new link</button>
    </form>
    <form v-else-if="link === 'verify'" class="mt-4 space-y-3" @submit.prevent="verify">
      <p class="text-sm">Enter the password you chose when you signed up to verify your email address. Did not sign up? Ignore the email; nothing is activated without that password.</p>
      <input v-model="password" aria-label="Your password" type="password" autocomplete="current-password" class="input w-full" required maxlength="72" />
      <p v-if="error" class="alert alert-error" role="alert">{{ error }}</p>
      <button class="btn btn-primary" :disabled="busy">Verify email address</button>
      <button v-if="error" type="button" class="btn btn-ghost" @click="requestAnother">Forgot the password? Request a reset link</button>
    </form>
    <form v-else class="mt-4 space-y-3" @submit.prevent="request">
      <select v-model="mode" aria-label="Recovery action" class="select">
        <option value="forgot">Forgot password</option>
        <option value="resend">Resend verification email</option>
      </select>
      <input v-model="email" aria-label="Account email" type="email" autocomplete="email" class="input w-full" required maxlength="254" />
      <p v-if="message" role="status">{{ message }}</p>
      <p v-if="error" class="alert alert-error" role="alert">{{ error }}</p>
      <button class="btn btn-primary" :disabled="busy">Continue</button>
    </form>
  </details>
</template>
