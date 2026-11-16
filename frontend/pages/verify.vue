<script setup lang="ts">
import { tokenFromHash } from '~/utils/publicPaths'

definePageMeta({ layout: false })
useHead({ title: 'Confirm email · JoobQ Console' })

const token = ref<string | null | 'loading'>('loading')
const state = ref<'ready' | 'busy' | 'done'>('ready')
const password = ref('')
const error = ref<string | null>(null)

onMounted(() => {
  token.value = tokenFromHash(window.location.hash)
  window.history.replaceState(null, '', window.location.pathname)
})

// A button, not a request on page load: mail scanners that open links must not use the link up.
async function confirm() {
  if (typeof token.value !== 'string' || token.value === 'loading') return
  state.value = 'busy'
  error.value = null
  try {
    await useJoobqApi().recovery.verifyEmail(token.value, password.value)
    password.value = ''
    state.value = 'done'
  } catch (e) {
    error.value = e instanceof Error ? e.message : 'Could not confirm the address'
    state.value = 'ready'
  }
}
</script>

<template>
  <main class="console-grid grid min-h-dvh place-items-center bg-background p-4 text-foreground">
    <Card class="console-panel w-full max-w-md shadow-xl">
      <CardHeader>
        <div class="mb-2 flex items-center gap-3">
          <JoobQBrandMark class="size-8 shrink-0" />
          <CardTitle class="text-xl font-bold">JoobQ Console</CardTitle>
        </div>
        <CardDescription>Confirm your email address.</CardDescription>
      </CardHeader>
      <CardContent>
        <p v-if="token === 'loading'" class="text-sm text-muted-foreground">Loading…</p>
        <div v-else-if="state === 'done'" class="grid gap-4">
          <p class="text-sm" role="status">Your address is confirmed and the account is active.</p>
          <NuxtLink to="/login" class="text-center text-sm text-foreground hover:underline">Sign in</NuxtLink>
        </div>
        <div v-else-if="!token" class="grid gap-4">
          <p class="text-sm text-muted-foreground" role="status">This link is incomplete. Open the link in the email as it was sent.</p>
          <NuxtLink to="/login" class="text-center text-sm text-foreground hover:underline">Back to sign in</NuxtLink>
        </div>
        <form v-else class="grid gap-4" @submit.prevent="confirm">
          <p class="text-sm text-muted-foreground">Enter the password you chose when you signed up. Did not sign up? Ignore the email: nothing is activated without that password.</p>
          <input v-model="password" aria-label="Your password" type="password" autocomplete="current-password" class="input w-full" required maxlength="72" />
          <p v-if="error" class="text-sm text-danger" role="alert">{{ error }}</p>
          <Button type="submit" :disabled="state === 'busy'">Confirm email address</Button>
        </form>
      </CardContent>
    </Card>
    <Toaster />
  </main>
</template>
