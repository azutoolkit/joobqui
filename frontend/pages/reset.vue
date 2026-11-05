<script setup lang="ts">
import { toast } from 'vue-sonner'
import { tokenFromHash } from '~/utils/publicPaths'

definePageMeta({ layout: false })
useHead({ title: 'Choose a new password · JoobQ Console' })

const token = ref<string | null | 'loading'>('loading')
const password = ref('')
const again = ref('')
const busy = ref(false)
const error = ref<string | null>(null)
const router = useRouter()

// The mailed link carries its token after the `#`, which the browser keeps to itself.
onMounted(() => {
  token.value = tokenFromHash(window.location.hash)
  // Keep the token out of the address bar, the history and anything that copies the URL.
  window.history.replaceState(null, '', window.location.pathname)
})

async function submit() {
  if (typeof token.value !== 'string' || token.value === 'loading') return
  if (password.value !== again.value) {
    error.value = 'The two passwords differ.'
    return
  }
  busy.value = true
  error.value = null
  try {
    await useJoobqApi().recovery.resetPassword(token.value, password.value)
    toast.success('Password changed. Sign in with the new one.')
    await router.replace('/login')
  } catch (e) {
    error.value = e instanceof Error ? e.message : 'Could not change the password'
  } finally {
    busy.value = false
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
        <CardDescription>Choose a new password.</CardDescription>
      </CardHeader>
      <CardContent>
        <p v-if="token === 'loading'" class="text-sm text-muted-foreground">Loading…</p>
        <div v-else-if="!token" class="grid gap-4">
          <p class="text-sm text-muted-foreground" role="status">This link is incomplete. Open the link in the email as it was sent, or ask for a new one.</p>
          <NuxtLink to="/forgot" class="text-center text-sm text-foreground hover:underline">Ask for a new link</NuxtLink>
        </div>
        <form v-else class="grid gap-4" @submit.prevent="submit">
          <div class="grid gap-1.5">
            <Label for="password">New password</Label>
            <Input id="password" v-model="password" type="password" autocomplete="new-password" minlength="8" required autofocus />
            <p class="text-xs text-muted-foreground">At least 8 characters, with upper and lower case, a number and a special character.</p>
          </div>
          <div class="grid gap-1.5"><Label for="again">Repeat the password</Label><Input id="again" v-model="again" type="password" autocomplete="new-password" required /></div>
          <p v-if="error" class="text-sm text-danger" role="alert">{{ error }} <NuxtLink v-if="/link|reset/i.test(error)" to="/forgot" class="underline">Ask for a new one.</NuxtLink></p>
          <Button type="submit" :disabled="busy">Change password</Button>
        </form>
      </CardContent>
    </Card>
    <Toaster />
  </main>
</template>
