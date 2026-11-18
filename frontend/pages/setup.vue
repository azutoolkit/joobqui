<script setup lang="ts">
import { CheckCircle2, CircleAlert, Loader2 } from 'lucide-vue-next'
import { ApiError } from '~/types/api'
import type { SetupCheck, SetupInput, SetupStatus } from '~/types/setup'
import { passwordSlot, redisPrefill, withPassword } from '~/utils/setupPrefill'

definePageMeta({ layout: false })
useHead({ title: 'Set up · JoobQ Console' })

const api = () => useJoobqApi()
const status = ref<SetupStatus | null>(null)
const notSetupMode = ref(false)
const loading = ref(true)
const busy = ref(false)
const error = ref<string | null>(null)
const fieldErrors = ref<Record<string, string>>({})

const code = ref('')
const publicUrl = ref('')
const redisMode = ref<'host' | 'url'>('host')
const redis = reactive({ url: '', host: '', port: 6379, user: '', password: '', tls: false, tls_verify: true })
const databaseUrl = ref('')
// Added to a PostgreSQL URL that names a user but no password (a suggested address has none).
const databasePassword = ref('')
// The password field is used only when the URL names a user without a password; otherwise it is off, with the reason.
const databasePasswordSlot = computed(() => passwordSlot(databaseUrl.value))
const databasePasswordHint = computed(() => ({
  user: '',
  no_user: 'The URL names no user: put one in it (postgres://user@host:5432/db) to give its password here.',
  in_url: 'The URL already carries a password.',
})[databasePasswordSlot.value])
const checks = ref<{ redis: SetupCheck; database: SetupCheck } | null>(null)
const restarting = ref(false)

// Why a device-code connect did not complete, by the code the server or the portal gave.
const connectErrors: Record<string, string> = {
  paid_license_required: 'Your organization needs an active paid self-hosted licence.',
  untrusted_license_signer: 'The licence could not be verified by this server. Update the server, then get a new code.',
  license_origin_mismatch: 'The licence was issued for another address. Check the public address and get a new code.',
  license_service_unavailable: 'The JoobQ portal could not be reached. Check this server\'s outbound network, then get a new code.',
  deployment_disabled: 'The JoobQ team disabled your organization\'s server at this address. Contact support.',
  deployment_limit_reached: 'Your organization has connected as many servers as its licence allows. Disable one on the licensing page, then get a new code.',
  too_many_pending_requests: 'Too many connect requests from this network. Wait ten minutes, then get a new code.',
  connect_unavailable: 'This build cannot connect to JoobQ.',
  data_dir_not_writable: 'Connected, but the licence could not be saved: the data directory is not writable.',
}
const connectMessage = (code: string | null | undefined) => (code ? (connectErrors[code] ?? 'Connecting to JoobQ did not complete. Get a new code.') : null)
// The connect step comes first when a licence is needed; the connections after it.
// A trial key stands in for the licence (trial mode): the connections come next, as after a connect.
const trial = computed(() => status.value?.trial ?? null)
const needsConnect = computed(() => !!status.value?.license_required && !status.value?.connected && !trial.value)
const trialKey = ref('')
const trialOpen = ref(false)
const trialUntil = computed(() => (trial.value ? new Date(trial.value.expires_at).toLocaleDateString(undefined, { year: 'numeric', month: 'long', day: 'numeric' }) : ''))
async function useTrialKey() {
  busy.value = true
  error.value = null
  try {
    status.value = await api().setup.trial(trialKey.value.trim())
    trialKey.value = ''
  }
  catch (e) {
    error.value = messageOf(e)
  }
  finally {
    busy.value = false
  }
}
const connect = computed(() => status.value?.connect ?? null)
const connectPending = computed(() => connect.value?.status === 'pending')
const connectOutcome = computed(() => {
  switch (connect.value?.status) {
    case 'denied': return 'The code was denied on the JoobQ portal. If that was not you, tell your organization\'s admins.'
    case 'expired': return 'The code expired before it was approved.'
    case 'failed': return connectMessage(connect.value.error)
    default: return null
  }
})
const minutesLeft = computed(() => Math.max(1, Math.ceil((connect.value?.expires_in ?? 0) / 60)))
let statusPoll: ReturnType<typeof setInterval> | undefined

// "Sign in with JoobQ": the server asks the portal for a code and polls it; this page shows the code and re-reads the
// status every two seconds until the code was approved (the licence is then saved) or denied, or expired.
async function startConnect() {
  busy.value = true
  error.value = null
  try {
    status.value = await api().setup.connect(publicUrl.value.trim())
    watchConnect()
  } catch (e) {
    error.value = e instanceof ApiError ? (connectMessage(e.code) ?? e.message) : messageOf(e)
  } finally {
    busy.value = false
  }
}
function watchConnect() {
  if (statusPoll) clearInterval(statusPoll)
  statusPoll = setInterval(async () => {
    try {
      status.value = await api().setup.status()
    } catch { /* the server is restarting or briefly away: try again */ }
    if (!connectPending.value && statusPoll) { clearInterval(statusPoll); statusPoll = undefined }
  }, 2000)
}
onBeforeUnmount(() => { if (statusPoll) clearInterval(statusPoll) })

// Fills the empty connection fields once from what the server suggests (a Compose file names its own services).
let prefilled = false
watch(status, (current) => {
  const suggested = current?.suggested
  if (prefilled || !suggested) return
  prefilled = true
  const r = redisPrefill(suggested.redis_url)
  if (r && !redis.url && !redis.host) {
    if (r.mode === 'host') Object.assign(redis, { host: r.host, port: r.port, user: r.user })
    else redis.url = r.url
    redisMode.value = r.mode
  }
  if (suggested.database_url && !databaseUrl.value) databaseUrl.value = suggested.database_url
})

const locked = (name: string) => status.value?.locked.includes(name) ?? false
const redisLocked = computed(() => ['REDIS_URL', 'REDIS_HOST', 'REDIS_PORT', 'REDIS_PASS'].some(locked))

onMounted(async () => {
  publicUrl.value = window.location.origin
  try {
    status.value = await api().setup.status()
    if (connectPending.value) watchConnect()
  } catch (e) {
    // A server that is set up has no setup routes: there is nothing to do here.
    notSetupMode.value = e instanceof ApiError && (e.status === 404 || e.status === 401)
    if (!notSetupMode.value) error.value = e instanceof Error ? e.message : 'The server could not be reached.'
  } finally {
    loading.value = false
  }
})

const messageOf = (e: unknown) => (e instanceof Error ? e.message : 'Something went wrong.')

async function submitCode() {
  busy.value = true
  error.value = null
  try {
    status.value = await api().setup.verifyCode(code.value.trim())
    if (connectPending.value) watchConnect()
  } catch (e) {
    error.value = messageOf(e)
  } finally {
    busy.value = false
  }
}

function input(): SetupInput {
  const r = redisMode.value === 'url'
    ? { url: redis.url.trim(), tls_verify: redis.tls_verify }
    : { host: redis.host.trim(), port: Number(redis.port) || 6379, user: redis.user.trim() || undefined, password: redis.password || undefined, tls: redis.tls, tls_verify: redis.tls_verify }
  return { public_url: status.value?.connected?.origin ?? publicUrl.value.trim(), redis: r, database_url: withPassword(databaseUrl.value.trim(), databasePassword.value) }
}

async function test() {
  busy.value = true
  error.value = null
  try {
    checks.value = await api().setup.test(input())
  } catch (e) {
    error.value = messageOf(e)
  } finally {
    busy.value = false
  }
}

async function finish() {
  busy.value = true
  error.value = null
  fieldErrors.value = {}
  try {
    await api().setup.complete(input())
    restarting.value = true
    await waitForServer()
  } catch (e) {
    if (e instanceof ApiError && e.code === 'setup_invalid' && e.details && typeof e.details === 'object') fieldErrors.value = e.details as Record<string, string>
    error.value = messageOf(e)
  } finally {
    busy.value = false
  }
}

// The server restarts into normal mode: wait until its health check stops saying `setup_required`, then sign in.
async function waitForServer() {
  const base = String(useRuntimeConfig().public.apiBase ?? '')
  for (let attempt = 0; attempt < 120; attempt++) {
    await new Promise((resolve) => setTimeout(resolve, 1000))
    try {
      const response = await fetch(`${base}/joobq/health/check`, { cache: 'no-store' })
      if (response.ok) {
        const body = await response.json().catch(() => ({}))
        if (body?.status !== 'setup_required') {
          window.location.href = `${base}/ui/login`
          return
        }
      }
    } catch {
      // still restarting
    }
  }
  error.value = 'The server did not come back within two minutes. Check its log, then reload this page.'
  restarting.value = false
}
</script>

<template>
  <main class="console-grid relative grid min-h-dvh place-items-center bg-background p-4 text-foreground">
    <Card class="console-panel w-full max-w-xl shadow-xl">
      <CardHeader>
        <div class="mb-2 flex items-center gap-3">
          <JoobQBrandMark class="size-8 shrink-0" />
          <CardTitle class="text-xl font-bold">Set up JoobQ</CardTitle>
          <Badge variant="outline" class="ml-auto font-mono text-[10px] uppercase">SELF-HOSTED</Badge>
        </div>
        <CardDescription v-if="!status?.code_verified">Enter the setup code printed in the server's log to continue.</CardDescription>
        <CardDescription v-else-if="needsConnect">Sign in with your JoobQ account to connect this server to your organization's licence.</CardDescription>
        <CardDescription v-else>Tell the server where its Redis and PostgreSQL are. You can change these later in Settings.</CardDescription>
      </CardHeader>
      <CardContent>
        <div v-if="loading" class="h-36 animate-pulse rounded bg-muted" aria-label="Loading" />

        <div v-else-if="notSetupMode" class="space-y-4">
          <p class="text-sm text-muted-foreground">This server is already set up.</p>
          <NuxtLink to="/login" class="inline-flex h-9 w-full items-center justify-center rounded-md bg-primary px-4 text-sm font-medium text-primary-foreground">Sign in</NuxtLink>
        </div>

        <div v-else-if="restarting" class="flex items-center gap-3 text-sm" role="status">
          <Loader2 class="size-5 animate-spin" /> Settings saved. The server is restarting; you will be sent to sign in.
        </div>

        <form v-else-if="status && !status.code_verified" class="grid gap-4" @submit.prevent="submitCode">
          <div class="grid gap-1.5">
            <Label for="setup-code">Setup code</Label>
            <Input id="setup-code" v-model="code" autocomplete="off" spellcheck="false" required autofocus placeholder="XXXX-XXXX-XXXX" class="font-mono" />
            <p class="text-xs text-muted-foreground">Look for “JoobQ is not set up yet” in the server's output (for example <code>docker logs</code>). A restart prints a new code.</p>
          </div>
          <p v-if="error" class="text-sm text-danger" role="alert">{{ error }}</p>
          <Button type="submit" :disabled="busy || !code.trim()">Continue</Button>
        </form>

        <div v-else-if="status && needsConnect" class="grid gap-5">
          <p v-if="status.enrollment_error" class="rounded border border-warning/40 p-3 text-sm text-warning" role="alert">{{ status.enrollment_error }}</p>
          <template v-if="connectPending && connect">
            <section class="grid gap-3 rounded-lg border p-4 text-center" aria-live="polite" data-testid="device-code">
              <p class="text-sm text-muted-foreground">Open the JoobQ portal, signed in as an admin of your organization, and enter this code:</p>
              <p class="select-all font-mono text-4xl font-bold tracking-[0.2em]" aria-label="Connect code">{{ connect.user_code }}</p>
              <a :href="connect.verification_uri_complete" target="_blank" rel="noopener noreferrer" class="inline-flex h-9 items-center justify-center rounded-md bg-primary px-4 text-sm font-medium text-primary-foreground">Open JoobQ</a>
              <p class="text-xs text-muted-foreground">or go to <span class="font-mono">{{ connect.verification_uri }}</span>. The code is also in the server's log, works once and expires in {{ minutesLeft }} minute{{ minutesLeft === 1 ? '' : 's' }}.</p>
              <p class="flex items-center justify-center gap-2 text-xs" role="status"><Loader2 class="size-4 animate-spin" /> Waiting for the code to be approved…</p>
            </section>
            <Button type="button" variant="outline" :disabled="busy" @click="startConnect">Get a new code</Button>
          </template>
          <template v-else>
            <section class="grid gap-1.5">
              <Label for="public-url">Public address</Label>
              <Input id="public-url" v-model="publicUrl" :disabled="locked('JOOBQUI_PUBLIC_URL')" required placeholder="https://jobs.example.com" />
              <p class="text-xs text-muted-foreground">The https address people open the console at. The licence is issued for it, and JoobQ sign-ins return to it.</p>
            </section>
            <p v-if="connectOutcome" class="text-sm text-danger" role="alert">{{ connectOutcome }}</p>
            <p v-if="error" class="text-sm text-danger" role="alert">{{ error }}</p>
            <Button type="button" :disabled="busy || !status?.connect_available || !publicUrl.trim()" @click="startConnect">{{ connect ? 'Get a new code' : 'Sign in with JoobQ' }}</Button>
            <p class="text-xs text-muted-foreground">You get a short code to approve on the JoobQ portal as an admin of an organization with a paid self-hosted licence. Only approve a code this page shows you. No licence key to copy: the server fetches it.</p>

            <section class="grid gap-2 border-t pt-4" data-testid="trial-key">
              <button v-if="!trialOpen" type="button" class="justify-self-start text-sm underline underline-offset-2" @click="trialOpen = true">Trying JoobQ? Use your 14-day trial key instead</button>
              <template v-else>
                <Label for="trial-key">Trial key</Label>
                <textarea id="trial-key" v-model="trialKey" rows="3" autocomplete="off" spellcheck="false" placeholder="eyJ…" class="w-full rounded-md border bg-background px-3 py-2 font-mono text-xs" />
                <p class="text-xs text-muted-foreground">Start the trial on Deployments &amp; licensing at app.joobq.io and paste the key here. The server then runs for 14 days without connecting to JoobQ; after that the console locks until you connect a paid licence, and your workers keep running.</p>
                <Button type="button" variant="outline" :disabled="busy || !trialKey.trim()" @click="useTrialKey">Use trial key</Button>
              </template>
            </section>
          </template>
        </div>

        <form v-else-if="status" class="grid gap-5" @submit.prevent="finish">
          <p v-if="status.connected" class="flex items-center gap-2 rounded border border-success/40 p-3 text-sm" role="status">
            <CheckCircle2 class="size-4 shrink-0 text-success" /> Connected to JoobQ<template v-if="status.connected.organization_name"> as <strong>{{ status.connected.organization_name }}</strong></template> ({{ status.connected.tier }} licence) for {{ status.connected.origin }}. Not your organization? Disable the server on the JoobQ licensing page and connect again.
          </p>
          <p v-if="!status.connected && trial" class="flex items-center gap-2 rounded border border-success/40 p-3 text-sm" role="status" data-testid="trial-accepted">
            <CheckCircle2 class="size-4 shrink-0 text-success" /> Trial key accepted: this server runs on it until {{ trialUntil }}.
          </p>
          <p v-if="!status.data_dir_writable" class="rounded border border-danger/40 p-3 text-sm text-danger" role="alert">
            {{ status.data_dir }} cannot be written. Mount a volume there (or set JOOBQUI_DATA_DIR) and restart the server.
          </p>

          <p v-if="status.data_dir_writable && !status.data_dir_persistent" class="rounded border border-warning/40 p-3 text-sm text-warning" role="alert">
            {{ status.data_dir }} is not a mounted volume: these settings, and the secrets the server generates, would be lost when the container is recreated. Mount a volume there before you continue.
          </p>

          <section v-if="!status.connected" class="grid gap-1.5">
            <Label for="public-url">Public address</Label>
            <Input id="public-url" v-model="publicUrl" :disabled="locked('JOOBQUI_PUBLIC_URL')" required placeholder="https://jobs.example.com" />
            <p class="text-xs text-muted-foreground">{{ locked('JOOBQUI_PUBLIC_URL') ? 'Set by the server\'s environment.' : 'The https address people open the console at. Sign-in links and emails use it.' }}</p>
            <p v-if="fieldErrors.public_url" class="text-xs text-danger">{{ fieldErrors.public_url }}</p>
          </section>

          <section class="grid gap-3">
            <div class="flex items-center justify-between">
              <h2 class="text-sm font-semibold">Redis</h2>
              <div v-if="!redisLocked" class="flex gap-1 text-xs">
                <Button type="button" size="sm" :variant="redisMode === 'host' ? 'secondary' : 'ghost'" @click="redisMode = 'host'">Host</Button>
                <Button type="button" size="sm" :variant="redisMode === 'url' ? 'secondary' : 'ghost'" @click="redisMode = 'url'">URL</Button>
              </div>
            </div>
            <p v-if="redisLocked" class="text-xs text-muted-foreground">Set by the server's environment.</p>
            <template v-else-if="redisMode === 'url'">
              <Input v-model="redis.url" aria-label="Redis URL" placeholder="rediss://user:password@redis.example.com:6380/0" autocomplete="off" />
            </template>
            <div v-else class="grid grid-cols-3 gap-2">
              <div class="col-span-2 grid gap-1"><Label for="redis-host">Host</Label><Input id="redis-host" v-model="redis.host" placeholder="redis" autocomplete="off" /></div>
              <div class="grid gap-1"><Label for="redis-port">Port</Label><Input id="redis-port" v-model.number="redis.port" type="number" min="1" max="65535" /></div>
              <div class="grid gap-1"><Label for="redis-user">User (optional)</Label><Input id="redis-user" v-model="redis.user" autocomplete="off" /></div>
              <div class="col-span-2 grid gap-1"><Label for="redis-password">Password (optional)</Label><Input id="redis-password" v-model="redis.password" type="password" autocomplete="new-password" /></div>
              <label class="col-span-3 flex items-center gap-2 text-sm"><input v-model="redis.tls" type="checkbox"> Use TLS</label>
            </div>
            <label v-if="!redisLocked && (redis.tls || redisMode === 'url')" class="flex items-center gap-2 text-sm"><input v-model="redis.tls_verify" type="checkbox"> Verify the TLS certificate</label>
            <p v-if="fieldErrors.redis" class="text-xs text-danger">{{ fieldErrors.redis }}</p>
          </section>

          <section class="grid gap-1.5">
            <Label for="database-url">PostgreSQL URL</Label>
            <Input id="database-url" v-model="databaseUrl" :disabled="locked('DATABASE_URL')" placeholder="postgres://joobq:password@postgres:5432/joobq" autocomplete="off" />
            <p class="text-xs text-muted-foreground">{{ locked('DATABASE_URL') ? 'Set by the server\'s environment.' : 'The database must exist; the server creates its tables.' }}</p>
            <template v-if="!locked('DATABASE_URL')">
              <Label for="database-password" class="mt-1">Password (if it is not in the URL)</Label>
              <Input id="database-password" v-model="databasePassword" type="password" autocomplete="new-password" :disabled="databasePasswordSlot !== 'user'" :aria-describedby="databasePasswordHint ? 'database-password-hint' : undefined" />
              <p v-if="databasePasswordHint" id="database-password-hint" class="text-xs text-muted-foreground">{{ databasePasswordHint }}</p>
            </template>
            <p v-if="fieldErrors.database_url" class="text-xs text-danger">{{ fieldErrors.database_url }}</p>
          </section>

          <ul v-if="checks" class="grid gap-1 text-sm" aria-label="Connection test">
            <li v-for="(check, name) in checks" :key="name" class="flex items-start gap-2">
              <CheckCircle2 v-if="check.ok" class="mt-0.5 size-4 shrink-0 text-success" /><CircleAlert v-else class="mt-0.5 size-4 shrink-0 text-danger" />
              <span><strong class="capitalize">{{ name === 'database' ? 'PostgreSQL' : 'Redis' }}:</strong> {{ check.message }}</span>
            </li>
          </ul>
          <p v-if="error" class="text-sm text-danger" role="alert">{{ error }}</p>
          <div class="flex gap-2">
            <Button type="button" variant="outline" :disabled="busy" @click="test">Test connections</Button>
            <Button type="submit" class="ml-auto" :disabled="busy || !status?.data_dir_writable">Save and start</Button>
          </div>
          <p class="text-xs text-muted-foreground">Saved encrypted in {{ status?.data_dir }}. Settings the environment sets always win.</p>
        </form>

        <p v-else-if="error" class="text-sm text-danger" role="alert">{{ error }}</p>
      </CardContent>
    </Card>
  </main>
</template>
