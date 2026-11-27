<script setup lang="ts">
import { consoleError } from './utils/errors'
import { provideConsoleActions } from './composables/useConsoleActions'
import { useConsoleShell } from './composables/useConsoleShell'
import { useEnvironment } from './composables/useEnvironment'
import { ArrowRight, ShieldCheck } from 'lucide-vue-next'
import { parseBilling, parsePlan, planPrice, rememberPlan } from './utils/plan'
import { PRIVACY_URL, TERMS_URL } from './utils/legal'
const scope = useEnvironment()
const route = useRoute()
const dark = ref(true)
// The shared toaster, charts and code blocks follow useColorMode: it is kept in step with `dark`.
const colorMode = useColorMode()
const token = ref(''), email = ref(''), password = ref(''), username = ref(''), organizationName = ref('')
const acceptTerms = ref(false)
const signInMode = ref<'password' | 'credential' | 'signup'>('password')
const ssoContinuation = () => window.location.pathname + window.location.search
const org = ref(''), factorCode = ref(''), loginNotice = ref('')
// `/ui/?signup=1&plan=pro&billing=monthly|yearly` (the website's pricing buttons) opens sign-up with that plan kept for checkout.
const chosenPlan = ref(parsePlan(typeof route.query.plan === 'string' ? route.query.plan : null))
const chosenBilling = ref(parseBilling(typeof route.query.billing === 'string' ? route.query.billing : null))
const chosenPlanText = computed(() => chosenPlan.value ? `Pro${chosenBilling.value ? `, ${chosenBilling.value} (${planPrice('pro', chosenBilling.value)})` : ''}` : '')
watch(() => [scope.ready.value, scope.capabilities.value.sign_up] as const, ([ready, policy]) => {
  if (!ready || route.query.signup !== '1') return
  if (chosenPlan.value) rememberPlan(chosenPlan.value, chosenBilling.value)
  if (policy === 'open' && !scope.identity.value) signInMode.value = 'signup'
}, { immediate: true })
function backToSignIn() { scope.signupSent.value = ''; signInMode.value = 'password'; loginNotice.value = ''; acceptTerms.value = false }
function verified() { scope.signupSent.value = ''; signInMode.value = 'password'; loginNotice.value = 'Email verified. Sign in to continue.' }
const toggleTheme = () => { dark.value = !dark.value }
provide('consoleTheme', { dark, toggle: toggleTheme })
const actions = provideConsoleActions()
const shell = useConsoleShell(toggleTheme, actions)
let themeFrame = 0
const theme = () => {
  const html = document.documentElement
  html.classList.add('console-theme-changing')
  html.dataset.theme = dark.value ? 'joobqui-dark' : 'joobqui-light'
  html.classList.toggle('dark', dark.value)
  localStorage.setItem('joobqui.theme', dark.value ? 'dark' : 'light')
  colorMode.preference = dark.value ? 'dark' : 'light'
  cancelAnimationFrame(themeFrame)
  themeFrame = requestAnimationFrame(() => { themeFrame = requestAnimationFrame(() => html.classList.remove('console-theme-changing')) })
}
onScopeDispose(() => { cancelAnimationFrame(themeFrame); if (import.meta.client) document.documentElement.classList.remove('console-theme-changing') })
onMounted(() => { dark.value = localStorage.getItem('joobqui.theme') !== 'light'; theme(); void scope.initialize(route.query.demo === '1') })
watch(() => route.query.demo === '1', value => { void scope.initialize(value) })
watch(dark, theme)
async function login() {
  try {
    if (scope.mfaChallenge.value) {
      await scope.loginMfa(factorCode.value)
      factorCode.value = ''
    } else if (signInMode.value === 'signup') {
      await scope.signup(email.value, username.value, password.value, organizationName.value, acceptTerms.value)
    } else if (signInMode.value === 'password') {
      await scope.loginPassword(email.value, password.value, org.value)
    } else {
      await scope.login(token.value, org.value)
    }
  } finally {
    token.value = ''
    password.value = ''
    acceptTerms.value = false
  }
}
async function logout() { if (await scope.logout()) await navigateTo('/') }
async function organization(id: string) { try { await scope.switchOrganization(id) } catch (e) { scope.error.value = consoleError(e) } }
</script>
<template>
  <ConsoleShellSkeleton v-if="!scope.ready.value" :collapsed="shell.collapsed.value" :demo="route.query.demo === '1'" />
  <main v-else-if="scope.identity.value?.mfa_enrolling" class="grid min-h-dvh place-items-center bg-base-200 p-5"><section class="console-panel max-w-lg p-8"><h1 class="text-xl font-semibold">Set up two-factor authentication</h1><p class="my-4">Your organization requires a second factor before you can open the console.</p><AccountMfa @completed="scope.initialize(false)" /><button class="btn btn-ghost mt-4" @click="logout">Sign out</button></section></main>
  <ConsoleShell v-else-if="scope.identity.value" :collapsed="shell.collapsed.value" :mobile-open="shell.mobileOpen.value" :profile-open="shell.profileOpen.value" :health="shell.health.value" :identity="scope.identity.value" :organization="scope.organization.value" :demo="scope.demo.value" :self-hosted="scope.selfHosted.value" :dark="dark" :path="route.path" @organization="organization" @collapsed="shell.setCollapsed" @mobile="shell.mobileOpen.value = $event" @profile="shell.profileOpen.value = $event" @command="shell.commandOpen.value = true" @switcher="shell.focusSwitcher" @theme="toggleTheme" @logout="logout">
    <p v-if="scope.error.value && route.path !== '/'" class="console-scope-error alert alert-error mb-5 text-sm" role="alert">{{ scope.error.value }}</p>
    <InvitationPrompt />
    <NuxtPage />
    <Toaster />
    <template #command><ConsoleCommandPalette :open="shell.commandOpen.value" :query="shell.query.value" :active="shell.active.value" :items="shell.results.value" @close="shell.commandOpen.value = false" @query="shell.query.value = $event" @active="shell.active.value = $event" @select="shell.execute" /></template>
  </ConsoleShell>
  <main v-else class="grid min-h-dvh place-items-center bg-base-200 p-5 text-base-content">
    <section v-if="scope.signupSent.value" class="console-panel w-full max-w-md p-8" aria-labelledby="signup-sent-title"><div class="mb-7 flex items-center gap-3"><JoobQBrandMark class="size-9 shrink-0" /><span class="text-2xl font-bold">JoobQUI</span><span class="badge badge-outline badge-sm ml-auto">LICENSE PORTAL</span></div><h1 id="signup-sent-title" class="text-xl font-semibold">Check your email</h1><p class="console-muted mt-3 text-sm leading-relaxed">We sent an email to <strong>{{ scope.signupSent.value }}</strong>. Follow its verification link to activate your account, then sign in{{ chosenPlan ? ` to buy ${chosenPlanText}` : '' }}. The link works for 24 hours. If the address already has an account, the email says so instead.</p><p class="console-muted mt-3 text-xs">No email? Check your spam folder, or use "Resend verification email" below.</p><button type="button" class="btn btn-primary mt-6 w-full" @click="backToSignIn">Back to sign in</button></section>
    <form v-else class="console-panel w-full max-w-md p-8" @submit.prevent="login"><p v-if="loginNotice && signInMode !== 'signup'" role="status" class="alert alert-success mb-4 text-xs">{{ loginNotice }}</p><div class="mb-7 flex items-center gap-3"><JoobQBrandMark class="size-9 shrink-0" /><span class="text-2xl font-bold">JoobQUI</span><span class="badge badge-outline badge-sm ml-auto">LICENSE PORTAL</span></div><h1 class="text-xl font-semibold">{{ signInMode === 'signup' ? 'Create your customer account' : 'Welcome to the License Portal' }}</h1><p class="console-muted mt-3 text-sm leading-relaxed">{{ signInMode === 'signup' ? 'Create an organization to purchase, renew, and manage self-hosted JoobQUI licenses.' : 'Sign in to manage your organization’s self-hosted licenses and deployments.' }}</p><label v-if="scope.mfaChallenge.value" class="fieldset mt-6"><span class="fieldset-legend">Authenticator or recovery code</span><input v-model="factorCode" class="input w-full" autocomplete="one-time-code" required maxlength="100" autofocus /></label><template v-else-if="signInMode === 'signup'"><p v-if="chosenPlan" class="badge badge-outline mt-4 h-auto py-1 text-left leading-snug">Plan: {{ chosenPlanText }} · you choose it again at checkout</p><label class="fieldset mt-6"><span class="fieldset-legend">Organization name</span><input v-model="organizationName" class="input w-full" type="text" required maxlength="120" placeholder="Acme Corp" /></label><label class="fieldset mt-2"><span class="fieldset-legend">Username</span><input v-model="username" class="input w-full" type="text" required minlength="3" maxlength="30" placeholder="ada_admin" /></label><label class="fieldset mt-2"><span class="fieldset-legend">Work email</span><input v-model="email" class="input w-full" type="email" autocomplete="username" required maxlength="254" /></label><label class="fieldset mt-2"><span class="fieldset-legend">Password</span><input v-model="password" class="input w-full" type="password" autocomplete="new-password" required minlength="12" maxlength="72" aria-describedby="signup-password-hint" /></label><p id="signup-password-hint" class="console-muted mt-1 text-[11px]">At least 12 characters.</p></template><template v-else-if="signInMode === 'password'"><label class="fieldset mt-6"><span class="fieldset-legend">Email</span><input v-model="email" class="input w-full" type="email" autocomplete="username" required maxlength="254" /></label><label class="fieldset mt-2"><span class="fieldset-legend">Password</span><input v-model="password" class="input w-full" type="password" autocomplete="current-password" required maxlength="72" /></label><label v-if="scope.capabilities.value.sso.enabled" class="fieldset mt-2"><span class="fieldset-legend">Organization ID <span class="console-muted font-normal">(for single sign-on)</span></span><input v-model="org" class="input w-full font-mono text-xs" autocomplete="off" placeholder="Your organization's ID, from your administrator" /></label></template><label v-else class="fieldset mt-6"><span class="fieldset-legend">Access credential</span><input v-model="token" class="input w-full" type="password" autocomplete="off" required maxlength="64" placeholder="Paste your credential" /></label><p v-if="scope.error.value" class="alert alert-error mt-4 text-xs" role="alert">{{ scope.error.value }}</p><label v-if="signInMode === 'signup' && !scope.mfaChallenge.value" class="mt-6 flex items-start gap-3 text-xs leading-relaxed"><input v-model="acceptTerms" type="checkbox" class="checkbox checkbox-primary checkbox-sm mt-0.5" required /><span>I agree, on behalf of my organization, to the <a :href="TERMS_URL" target="_blank" rel="noopener noreferrer" class="link">Terms of Service</a>, including automatic renewal, and acknowledge the <a :href="PRIVACY_URL" target="_blank" rel="noopener noreferrer" class="link">Privacy Policy</a>.</span></label><button class="btn btn-primary w-full" :class="signInMode === 'signup' && !scope.mfaChallenge.value ? 'mt-3' : 'mt-6'" :disabled="scope.pending.value || (scope.mfaChallenge.value ? !factorCode : signInMode === 'signup' ? !email || !username || !password || !organizationName || !acceptTerms : signInMode === 'credential' ? !token : !email || !password)"><span v-if="scope.pending.value" class="loading loading-spinner loading-xs" />{{ signInMode === 'signup' ? 'Create account' : 'Open portal' }} <ArrowRight class="size-4" /></button><button v-if="!scope.mfaChallenge.value && scope.capabilities.value.sign_up === 'open'" type="button" class="btn btn-ghost mt-2 w-full text-xs" @click="signInMode = signInMode === 'signup' ? 'password' : 'signup'; acceptTerms = false">{{ signInMode === 'signup' ? 'Already have an organization? Sign in' : 'New customer? Create an organization' }}</button><button v-if="scope.capabilities.value.access_credential_login && !scope.mfaChallenge.value && signInMode !== 'signup'" type="button" class="btn btn-ghost mt-1 w-full text-xs" @click="signInMode = signInMode === 'password' ? 'credential' : 'password'">{{ signInMode === 'password' ? 'Use an access credential' : 'Use email and password' }}</button><a v-if="scope.capabilities.value.sso.enabled && org && signInMode !== 'signup'" :href="`/auth/oidc/start?organization_id=${encodeURIComponent(org)}&continue=${encodeURIComponent(ssoContinuation())}`" class="btn btn-outline mt-3 w-full">Sign in with SSO</a><p class="console-muted mt-6 flex items-center gap-2 text-xs"><ShieldCheck class="size-4" /> Protected with HttpOnly browser sessions.</p></form>
    <AccountRecovery v-if="scope.capabilities.value.recovery" @verified="verified" />
  </main>
</template>
