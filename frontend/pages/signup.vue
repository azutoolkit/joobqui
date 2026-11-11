<script setup lang="ts">
import { toast } from 'vue-sonner'
import type { SignUpPolicy } from '~/types/api'

definePageMeta({ layout: false })
useHead({ title: 'Create account · JoobQ Console' })

const email = ref('')
const username = ref('')
const password = ref('')
const invite = ref('')
const busy = ref(false)
const resent = ref(false)
const checkEmail = ref(false) // the account exists but waits for the mailed link (email verification is on)
const error = ref<string | null>(null)
const router = useRouter()

// What the server allows is public: the form only appears where an account can be made.
const policy = ref<SignUpPolicy | 'loading' | 'unknown'>('loading')
onMounted(async () => {
  // A server that signs people in through the shared JoobQ account has no local sign-up at all: an old link to this
  // page (GET /accounts/new redirects here) goes to sign-in, which offers that account. Asked as the login page asks.
  try {
    if (useRuntimeConfig().public.mockMode !== true) {
      const response = await fetch(`${String(useRuntimeConfig().public.apiBase ?? '')}/api/v1/license`, { credentials: 'same-origin' })
      if (response.ok && (await response.json()).shared_login === true) {
        await router.replace('/login')
        return
      }
    }
  } catch {
    // no licence answer: the sign-up policy below decides what the page shows
  }
  try {
    policy.value = (await useJoobqApi().capabilities()).sign_up ?? 'unknown'
  } catch {
    policy.value = 'unknown'
  }
})

async function resend() {
  try {
    await useJoobqApi().recovery.resendVerification(email.value.trim())
    resent.value = true
  } catch (e) {
    error.value = e instanceof Error ? e.message : 'Could not send the email again'
  }
}

async function submit() {
  busy.value = true
  error.value = null
  try {
    const created = await useJoobqApi().accounts.create(email.value, username.value, password.value, policy.value === 'invite' ? invite.value.trim() : undefined)
    if (created.verification_required) {
      checkEmail.value = true
      return
    }
    toast.success('Account created. Sign in to continue.')
    await router.replace('/login')
  } catch (e) {
    error.value = e instanceof Error ? e.message : 'Could not create the account'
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
        <CardDescription>{{ checkEmail ? 'Almost there.' : policy === 'closed' ? 'Sign-up is closed.' : 'Create an account.' }}</CardDescription>
      </CardHeader>
      <CardContent>
        <div v-if="checkEmail" class="grid gap-4">
          <p class="text-sm" role="status">Check your email. We sent a link to <strong>{{ email }}</strong>; the account is switched on when you follow it.</p>
          <p class="text-xs text-muted-foreground">The link works once and expires in 24 hours.</p>
          <p v-if="error" class="text-sm text-danger" role="alert">{{ error }}</p>
          <Button variant="outline" size="sm" :disabled="resent" @click="resend">{{ resent ? 'Sent again, if it was needed' : 'Send the email again' }}</Button>
          <NuxtLink to="/login" class="text-center text-sm text-foreground hover:underline">Back to sign in</NuxtLink>
        </div>
        <p v-else-if="policy === 'loading'" class="text-sm text-muted-foreground">Loading…</p>
        <div v-else-if="policy === 'closed' || policy === 'unknown'" class="grid gap-4">
          <p class="text-sm text-muted-foreground" role="status">
            {{ policy === 'closed' ? 'New accounts are made by an administrator. Ask for one, then sign in.' : 'Could not ask the server whether sign-up is open.' }}
          </p>
          <NuxtLink to="/login" class="text-center text-sm text-foreground hover:underline">Back to sign in</NuxtLink>
        </div>
        <form v-else class="grid gap-4" @submit.prevent="submit">
          <div v-if="policy === 'invite'" class="grid gap-1.5">
            <Label for="invite">Invite code</Label>
            <Input id="invite" v-model="invite" autocomplete="off" required autofocus />
            <p class="text-xs text-muted-foreground">An administrator gives you this. It works once.</p>
          </div>
          <div class="grid gap-1.5"><Label for="email">Email</Label><Input id="email" v-model="email" type="email" autocomplete="email" required :autofocus="policy === 'open'" /></div>
          <div class="grid gap-1.5">
            <Label for="username">Username</Label>
            <Input id="username" v-model="username" autocomplete="username" minlength="3" maxlength="30" pattern="[A-Za-z0-9_]+" required />
            <p class="text-xs text-muted-foreground">3 to 30 letters, numbers or underscores.</p>
          </div>
          <div class="grid gap-1.5">
            <Label for="password">Password</Label>
            <Input id="password" v-model="password" type="password" autocomplete="new-password" minlength="8" required />
            <p class="text-xs text-muted-foreground">At least 8 characters, with upper and lower case, a number and a special character.</p>
          </div>
          <p v-if="error" class="text-sm text-danger" role="alert">{{ error }}</p>
          <Button type="submit" :disabled="busy">Create account</Button>
          <p class="text-center text-sm text-muted-foreground">Already have an account? <NuxtLink to="/login" class="text-foreground hover:underline">Sign in</NuxtLink></p>
        </form>
      </CardContent>
    </Card>
    <Toaster />
  </main>
</template>
