<script setup lang="ts">
import { toast } from 'vue-sonner'

definePageMeta({ layout: false })
useHead({ title: 'Sign in · JoobQ Console' })

const user = ref('')
const password = ref('')
const busy = ref(false)
const error = ref<string | null>(null)
const router = useRouter()
const canSignUp = ref(false)

// The link to the sign-up page only appears where the server takes sign-ups (the answer is public).
onMounted(async () => {
  try {
    const policy = (await useJoobqApi().capabilities()).sign_up
    canSignUp.value = policy === 'open' || policy === 'invite'
  } catch {
    canSignUp.value = false
  }
})

async function submit() {
  busy.value = true
  error.value = null
  try {
    const api = useJoobqApi()
    const session = await api.session.login(user.value, password.value)
    useUiStore().role = session.role
    useUiStore().capabilities = await api.capabilities()
    toast.success('Signed in')
    await router.replace('/')
  } catch (e) {
    error.value = e instanceof Error ? e.message : 'Sign in failed'
  } finally {
    busy.value = false
  }
}
</script>

<template>
  <main class="grid min-h-dvh place-items-center p-4">
    <Card class="w-full max-w-sm">
      <CardHeader><CardTitle class="text-lg">JoobQ Console</CardTitle><CardDescription>Sign in to continue.</CardDescription></CardHeader>
      <CardContent>
        <form class="grid gap-4" @submit.prevent="submit">
          <div class="grid gap-1.5"><Label for="user">Username</Label><Input id="user" v-model="user" autocomplete="username" required autofocus /></div>
          <div class="grid gap-1.5">
            <div class="flex items-baseline justify-between"><Label for="password">Password</Label><NuxtLink to="/forgot" class="text-xs text-muted-foreground hover:text-foreground hover:underline">Forgot password?</NuxtLink></div>
            <Input id="password" v-model="password" type="password" autocomplete="current-password" required />
          </div>
          <p v-if="error" class="text-sm text-danger" role="alert">{{ error }}</p>
          <Button type="submit" :disabled="busy">Sign in</Button>
          <p v-if="canSignUp" class="text-center text-sm text-muted-foreground">New here? <NuxtLink to="/signup" class="text-foreground hover:underline">Create an account</NuxtLink></p>
        </form>
      </CardContent>
    </Card>
    <Toaster />
  </main>
</template>
