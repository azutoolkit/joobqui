<script setup lang="ts">
import { Moon, ShieldCheck, Sun } from 'lucide-vue-next'
import { toast } from 'vue-sonner'
import { ApiError, type SessionInfo } from '~/types/api'
import { ssoErrorMessage, ssoStartUrl } from '~/utils/sso'

definePageMeta({ layout: false })
useHead({ title: 'Sign in · JoobQ Console' })

const colorMode = useColorMode()
const toggleTheme = () => {
  colorMode.preference = colorMode.value === 'dark' ? 'light' : 'dark'
}

const user = ref('')
const password = ref('')
const busy = ref(false)
const router = useRouter()
const route = useRoute()
const canSignUp = ref(false)
const sharedSaaS = ref(false), checkingLicense = ref(true)
// The server is connected to JoobQ: members of its organization sign in with their JoobQ account (local accounts still work).
const joobqSignIn = ref(false)
const joobqStart = () => `${String(useRuntimeConfig().public.apiBase ?? '')}/api/v1/saas/start`
const sso = ref<{ name: string; only: boolean } | null>(null)
// Where single sign-on sent the browser back to after a refusal (coarse on purpose; the audit log has the reason).
const licensedErrors: Record<string, string> = {
  paid_license_required: 'Your organization needs an active paid self-hosted license.',
  invalid_login_state: 'This sign-in attempt expired or belongs to another browser. Start again.',
  license_service_unavailable: 'JoobQ could not be reached. Please retry.',
  untrusted_license_signer: 'Update this installation to trust the current JoobQUI licensing key. Contact your administrator.',
  invalid_license_proof: 'The deployment could not verify its license. Start again or contact your administrator.',
  invalid_license_response: 'The deployment could not verify its SaaS authorization. Contact your administrator.',
  login_denied: 'Sign-in was canceled. You can start again.',
}
const error = ref<string | null>(licensedErrors[String(route.query.saas_error ?? '')] ?? ssoErrorMessage(route.query.sso_error))
// The second step: the password was right and the account has an authenticator.
const challenge = ref<string | null>(null)
const code = ref('')

// The links below the form only appear where the server offers them (the answer is public).
onMounted(async () => {
  try {
    if (useRuntimeConfig().public.mockMode !== true) {
      const response = await fetch(`${String(useRuntimeConfig().public.apiBase ?? '')}/api/v1/license`, { credentials: 'same-origin' })
      if (response.ok) {
        const info = await response.json()
        sharedSaaS.value = info.shared_login === true
        joobqSignIn.value = info.joobq_sign_in === true
      }
    }
  } catch {
    sharedSaaS.value = false
  } finally {
    checkingLicense.value = false
  }
  if (sharedSaaS.value) return
  try {
    const capabilities = await useJoobqApi().capabilities()
    const policy = capabilities.sign_up
    canSignUp.value = policy === 'open' || policy === 'invite'
    sso.value = capabilities.sso?.enabled ? { name: capabilities.sso.name, only: capabilities.sso.only } : null
  } catch {
    canSignUp.value = false
  }
})

function startSso() {
  window.location.href = ssoStartUrl(String(useRuntimeConfig().public.apiBase ?? ''))
}

async function signedIn(session: SessionInfo) {
  const api = useJoobqApi()
  const ui = useUiStore()
  ui.role = session.role
  ui.mfaEnrolling = session.mfa_enrolling ?? false
  ui.capabilities = await api.capabilities()
  toast.success('Signed in')
  // A role that must have two-factor authentication goes straight to setting it up.
  await router.replace(ui.mfaEnrolling ? '/security' : '/')
}

async function submit() {
  busy.value = true
  error.value = null
  try {
    await signedIn(await useJoobqApi().session.login(user.value, password.value))
  } catch (e) {
    if (e instanceof ApiError && e.mfaRequired && e.mfaChallenge) {
      challenge.value = e.mfaChallenge
      code.value = ''
    } else error.value = e instanceof Error ? e.message : 'Sign in failed'
  } finally {
    busy.value = false
  }
}

async function submitCode() {
  if (!challenge.value) return
  busy.value = true
  error.value = null
  try {
    await signedIn(await useJoobqApi().session.completeMfa(challenge.value, code.value.trim()))
  } catch (e) {
    // The challenge is spent (expired, used, or too many wrong codes): the password has to be entered again.
    if (e instanceof ApiError && (e.code === 'mfa_challenge_invalid' || e.status === 429)) {
      challenge.value = null
      password.value = ''
    }
    error.value = e instanceof Error ? e.message : 'Sign in failed'
  } finally {
    busy.value = false
  }
}

function startOver() {
  challenge.value = null
  code.value = ''
  password.value = ''
  error.value = null
}
</script>

<template>
  <main class="relative grid min-h-dvh place-items-center bg-background p-4 text-foreground">
    <Button
      variant="ghost"
      size="icon"
      class="fixed right-4 top-4 text-muted-foreground hover:text-foreground"
      aria-label="Toggle theme"
      @click="toggleTheme"
    >
      <ClientOnly><Sun v-if="colorMode.value === 'dark'" /><Moon v-else /><template #fallback><Moon /></template></ClientOnly>
    </Button>
    <Card class="console-panel w-full max-w-md">
      <CardHeader>
        <div class="mb-2 flex items-center gap-3">
          <JoobQBrandMark class="size-8 shrink-0" />
          <CardTitle class="text-xl font-bold">JoobQ Console</CardTitle>
          <Badge variant="outline" class="ml-auto font-mono text-[10px] uppercase">SELF-HOSTED</Badge>
        </div>
        <CardDescription>{{ challenge ? 'Enter the code from your authenticator app.' : 'Sign in to continue.' }}</CardDescription>
      </CardHeader>
      <CardContent>
        <div v-if="checkingLicense" class="h-36 animate-pulse rounded bg-muted" aria-label="Checking sign-in policy" /><div v-else-if="sharedSaaS" class="space-y-4"><p class="text-sm text-muted-foreground">Sign in with your JoobQUI SaaS account. Your organization must have an active paid self-hosted license.</p><a class="inline-flex h-9 w-full items-center justify-center rounded-md bg-primary px-4 text-sm font-medium text-primary-foreground transition-colors hover:bg-primary-hover" :href="`${String(useRuntimeConfig().public.apiBase ?? '')}/api/v1/saas/start`">Sign in with JoobQUI SaaS</a><p v-if="error" class="text-sm text-danger" role="alert">{{ error }}</p></div><form v-else-if="challenge" class="grid gap-4" @submit.prevent="submitCode">
          <div class="grid gap-1.5">
            <Label for="code">Code</Label>
            <Input id="code" v-model="code" autocomplete="one-time-code" inputmode="text" spellcheck="false" required autofocus placeholder="123456" />
            <p class="text-xs text-muted-foreground">Lost your phone? Use one of your recovery codes instead; each works once.</p>
          </div>
          <p v-if="error" class="text-sm text-danger" role="alert">{{ error }}</p>
          <Button type="submit" :disabled="busy || !code.trim()">Verify</Button>
          <Button type="button" variant="ghost" @click="startOver">Back</Button>
        </form>

        <form v-else class="grid gap-4" @submit.prevent="submit">
          <a v-if="joobqSignIn" class="inline-flex h-9 w-full items-center justify-center rounded-md bg-primary px-4 text-sm font-medium text-primary-foreground transition-colors hover:bg-primary-hover" :href="joobqStart()">Sign in with JoobQ</a>
          <p v-if="joobqSignIn" class="text-center text-xs text-muted-foreground">or with an account on this server</p>
          <Button v-if="sso" type="button" variant="outline" @click="startSso">Sign in with {{ sso.name }}</Button>
          <p v-if="sso" class="text-center text-xs text-muted-foreground">{{ sso.only ? 'Passwords work for admins only.' : 'or with a password' }}</p>
          <div class="grid gap-1.5"><Label for="user">Username</Label><Input id="user" v-model="user" autocomplete="username" required :autofocus="!sso" /></div>
          <div class="grid gap-1.5">
            <div class="flex items-baseline justify-between"><Label for="password">Password</Label><NuxtLink to="/forgot" class="text-xs text-muted-foreground hover:text-foreground hover:underline">Forgot password?</NuxtLink></div>
            <Input id="password" v-model="password" type="password" autocomplete="current-password" required />
          </div>
          <p v-if="error" class="text-sm text-danger" role="alert">{{ error }}</p>
          <Button type="submit" :variant="joobqSignIn ? 'outline' : 'default'" :disabled="busy">Sign in</Button>
          <p v-if="canSignUp" class="text-center text-sm text-muted-foreground">New here? <NuxtLink to="/signup" class="text-foreground underline underline-offset-2">Create an account</NuxtLink></p>
          <p class="mt-2 flex items-center gap-2 text-xs text-muted-foreground"><ShieldCheck class="size-4 text-success" /> Protected with HttpOnly browser sessions.</p>
        </form>
      </CardContent>
    </Card>
    <Toaster />
  </main>
</template>
