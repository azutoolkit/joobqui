<script setup lang="ts">
import type { Component } from 'vue'
import { consoleError } from './utils/errors'
import { provideConsoleActions } from './composables/useConsoleActions'
import { useConsoleShell } from './composables/useConsoleShell'
import { useEnvironment } from './composables/useEnvironment'
import { Activity, ArrowRight, ShieldCheck } from 'lucide-vue-next'
const scope = useEnvironment()
const route = useRoute()
const operationsReady = useState<boolean>('operations:ready', () => false)
const operationsError = useState<string>('operations:error', () => '')
const operationsRetry = useState<number>('operations:retry', () => 0)
const operationPages: Record<string, Component> = {
  queues: defineAsyncComponent(() => import('~/pages/queues/index.vue')),
  jobs: defineAsyncComponent(() => import('~/pages/jobs/index.vue')),
  dlq: defineAsyncComponent(() => import('~/pages/dlq/index.vue')),
  workers: defineAsyncComponent(() => import('~/pages/workers/index.vue')),
  workflows: defineAsyncComponent(() => import('~/pages/workflows/index.vue')),
  'workflow-builds': defineAsyncComponent(() => import('~/pages/workflow-builds/index.vue')),
  'workflow-schedules': defineAsyncComponent(() => import('~/pages/workflow-schedules/index.vue')),
  'workflow-archive': defineAsyncComponent(() => import('~/pages/workflow-archive/index.vue')),
  schedules: defineAsyncComponent(() => import('~/pages/schedules/index.vue')),
  alerts: defineAsyncComponent(() => import('~/pages/alerts/index.vue')),
  access: defineAsyncComponent(() => import('~/pages/access.vue')),
  audit: defineAsyncComponent(() => import('~/pages/audit.vue')),
  security: defineAsyncComponent(() => import('~/pages/security.vue')),
  settings: defineAsyncComponent(() => import('~/pages/settings.vue')),
}
const selfHostedPageNames = new Set(['access', 'audit', 'security', 'settings'])
const selfHostedResource = computed(() => {
  const name = route.path.replace(/^\//, '')
  return scope.selfHosted.value && selfHostedPageNames.has(name) ? name : ''
})
const activeOperationResource = computed(() => String(route.meta.operationsResource || selfHostedResource.value || ''))
const selectedEnvironment = computed(() => scope.environments.value.find(item => item.id === scope.environment.value))
const hasOperationsService = computed(() => !scope.demo.value && (scope.selfHosted.value || Boolean(selectedEnvironment.value?.observation?.reasons?.includes('private_operations_service'))))
const useOperationsSurface = computed(() => Boolean(route.meta.operations || selfHostedResource.value || (route.meta.operationsResource && hasOperationsService.value)))
const dark = ref(true)
const token = ref(''), email = ref(''), password = ref('')
const signInMode = ref<'password' | 'credential'>('password')
const ssoContinuation = () => window.location.pathname + window.location.search
const org = ref(''), factorCode = ref('')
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
  cancelAnimationFrame(themeFrame)
  themeFrame = requestAnimationFrame(() => { themeFrame = requestAnimationFrame(() => html.classList.remove('console-theme-changing')) })
}
onScopeDispose(() => { cancelAnimationFrame(themeFrame); if (import.meta.client) document.documentElement.classList.remove('console-theme-changing') })
onMounted(() => { dark.value = localStorage.getItem('joobqui.theme') !== 'light'; theme(); void scope.initialize(route.query.demo === '1') })
watch(() => route.query.demo === '1', value => { void scope.initialize(value) })
watch(dark, theme)
async function login() { try { if (scope.mfaChallenge.value) { await scope.loginMfa(factorCode.value); factorCode.value = '' } else if (signInMode.value === 'password') await scope.loginPassword(email.value, password.value, org.value); else await scope.login(token.value, org.value) } finally { token.value = ''; password.value = '' } }
async function logout() { if (await scope.logout()) await navigateTo('/') }
async function organization(id: string) { try { await scope.switchOrganization(id) } catch (e) { scope.error.value = consoleError(e) } }
</script>
<template>
  <ConsoleShellSkeleton v-if="!scope.ready.value" :collapsed="shell.collapsed.value" :demo="route.query.demo === '1'" />
  <main v-else-if="scope.identity.value?.mfa_enrolling" class="grid min-h-dvh place-items-center bg-base-200 p-5"><section class="console-panel max-w-lg p-8"><h1 class="text-xl font-semibold">Set up two-factor authentication</h1><p class="my-4">Your organization requires a second factor before you can open the console.</p><AccountMfa @completed="scope.initialize(false)" /><button class="btn btn-ghost mt-4" @click="logout">Sign out</button></section></main>
  <ConsoleShell v-else-if="scope.identity.value" :collapsed="shell.collapsed.value" :mobile-open="shell.mobileOpen.value" :profile-open="shell.profileOpen.value" :health="shell.health.value" :environments-loading="scope.environmentsLoading.value" :identity="scope.identity.value" :environments="scope.environments.value" :organization="scope.organization.value" :environment="scope.environment.value" :demo="scope.demo.value" :self-hosted="scope.selfHosted.value" :dark="dark" :path="route.path" @organization="organization" @environment="scope.switchEnvironment" @collapsed="shell.setCollapsed" @mobile="shell.mobileOpen.value = $event" @profile="shell.profileOpen.value = $event" @command="shell.commandOpen.value = true" @switcher="shell.focusSwitcher" @theme="toggleTheme" @logout="logout">
    <p v-if="scope.error.value && route.path !== '/'" class="console-scope-error alert alert-error mb-5 text-sm" role="alert">{{ scope.error.value }}</p>
    <template v-if="useOperationsSurface">
      <section v-if="!scope.environment.value" class="console-panel p-8 text-center"><h1 class="text-xl font-semibold">Select an environment</h1><p class="console-muted mt-3">Choose an environment in the header to operate its queues and workflows.</p><NuxtLink v-if="!scope.environments.value.length" to="/connect" class="btn btn-primary mt-5">Connect environment</NuxtLink></section>
      <section v-else-if="operationsError" class="alert alert-error flex items-center justify-between gap-3" role="alert"><span>{{ operationsError }}</span><button type="button" class="btn btn-xs btn-ghost" @click="operationsRetry++">Retry</button></section>
      <div v-else-if="!operationsReady" class="skeleton h-64" aria-label="Loading environment controls" />
      <div v-else class="console-operation-surface"><component :is="operationPages[activeOperationResource]" v-if="activeOperationResource" :key="`${scope.organization.value}:${scope.environment.value}:${activeOperationResource}`" /><NuxtPage v-else :key="`${scope.organization.value}:${scope.environment.value}`" /></div>
    </template>
    <NuxtPage v-else />
    <Toaster />
    <template #command><ConsoleCommandPalette :open="shell.commandOpen.value" :query="shell.query.value" :active="shell.active.value" :items="shell.results.value" @close="shell.commandOpen.value = false" @query="shell.query.value = $event" @active="shell.active.value = $event" @select="shell.execute" /></template>
  </ConsoleShell>
  <main v-else class="console-grid grid min-h-dvh place-items-center bg-base-200 p-5 text-base-content">
    <form class="console-panel w-full max-w-md p-8 shadow-xl" @submit.prevent="login"><div class="mb-7 flex items-center gap-3"><Activity class="size-9 text-primary" /><span class="text-2xl font-bold">JoobQUI</span><span class="badge badge-outline badge-sm ml-auto">CONTROL PLANE</span></div><h1 class="text-xl font-semibold">Welcome to your operations console</h1><p class="console-muted mt-3 text-sm leading-relaxed">Sign in to manage your organization’s queues and workflows across environments.</p><label v-if="scope.mfaChallenge.value" class="fieldset mt-6"><span class="fieldset-legend">Authenticator or recovery code</span><input v-model="factorCode" class="input w-full" autocomplete="one-time-code" required maxlength="100" autofocus /></label><template v-else-if="signInMode === 'password'"><label class="fieldset mt-6"><span class="fieldset-legend">Email</span><input v-model="email" class="input w-full" type="email" autocomplete="username" required maxlength="254" /></label><label class="fieldset mt-2"><span class="fieldset-legend">Password</span><input v-model="password" class="input w-full" type="password" autocomplete="current-password" required maxlength="72" /></label></template><label v-else class="fieldset mt-6"><span class="fieldset-legend">Access credential</span><input v-model="token" class="input w-full" type="password" autocomplete="off" required maxlength="64" placeholder="Paste your credential" /></label><label class="fieldset mt-2"><span class="fieldset-legend">Organization ID <span class="console-muted font-normal">(for account sessions)</span></span><input v-model="org" class="input w-full font-mono text-xs" autocomplete="off" placeholder="Optional organization UUID" /></label><p v-if="scope.error.value" class="alert alert-error mt-4 text-xs" role="alert">{{ scope.error.value }}</p><button class="btn btn-primary mt-6 w-full" :disabled="scope.pending.value || (scope.mfaChallenge.value ? !factorCode : signInMode === 'credential' ? !token : !email || !password)"><span v-if="scope.pending.value" class="loading loading-spinner loading-xs" />Open console <ArrowRight class="size-4" /></button><button v-if="scope.capabilities.value.access_credential_login && !scope.mfaChallenge.value" type="button" class="btn btn-ghost mt-2 w-full text-xs" @click="signInMode = signInMode === 'password' ? 'credential' : 'password'">{{ signInMode === 'password' ? 'Use an access credential' : 'Use email and password' }}</button><a v-if="scope.capabilities.value.sso.enabled && org" :href="`/auth/oidc/start?organization_id=${encodeURIComponent(org)}&continue=${encodeURIComponent(ssoContinuation())}`" class="btn btn-outline mt-3 w-full">Sign in with SSO</a><p v-if="scope.capabilities.value.sso.enabled && !org" class="text-sm mt-3">Enter your organization ID to sign in with SSO.</p><NuxtLink to="/?demo=1" class="btn btn-ghost mt-3 w-full">Explore the demo</NuxtLink><p class="console-muted mt-6 flex items-center gap-2 text-xs"><ShieldCheck class="size-4" /> Protected with HttpOnly browser sessions.</p></form>
    <AccountRecovery v-if="scope.capabilities.value.recovery" />
  </main>
</template>
