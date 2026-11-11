<script setup lang="ts">
import { CheckCircle2, CircleAlert, Loader2 } from 'lucide-vue-next'
import { ApiError } from '~/types/api'
import type { SetupCheck, SetupInput, SetupStatus } from '~/types/setup'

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
const checks = ref<{ redis: SetupCheck; database: SetupCheck } | null>(null)
const restarting = ref(false)

const route = useRoute()
const connectErrors: Record<string, string> = {
  invalid_login_state: 'That sign-in expired or was started elsewhere. Sign in again.',
  invalid_enrollment_code: 'That sign-in expired or was already used. Sign in again.',
  paid_license_required: "This organization's licence is on hold. Contact support.",
  untrusted_license_signer: 'The licence could not be verified by this server. Update the server, then sign in again.',
  license_origin_mismatch: 'The licence was issued for another address. Check the public address and sign in again.',
  license_service_unavailable: 'The JoobQ portal could not be reached. Try again.',
  connect_unavailable: 'This build cannot connect to JoobQ.',
}
const connectError = computed(() => {
  const code = String(route.query.connect_error ?? '')
  return code ? (connectErrors[code] ?? 'Signing in with JoobQ did not complete. Try again.') : null
})
// The connect step comes first when a licence is needed; the connections after it.
const needsConnect = computed(() => !!status.value?.license_required && !status.value?.connected)

function signInWithJoobQ() {
  const base = String(useRuntimeConfig().public.apiBase ?? '')
  window.location.href = `${base}/api/v1/setup/connect?${new URLSearchParams({ public_url: publicUrl.value.trim() })}`
}

const locked = (name: string) => status.value?.locked.includes(name) ?? false
const redisLocked = computed(() => ['REDIS_URL', 'REDIS_HOST', 'REDIS_PORT', 'REDIS_PASS'].some(locked))

onMounted(async () => {
  publicUrl.value = window.location.origin
  try {
    status.value = await api().setup.status()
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
  return { public_url: status.value?.connected?.origin ?? publicUrl.value.trim(), redis: r, database_url: databaseUrl.value.trim() }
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
          <section class="grid gap-1.5">
            <Label for="public-url">Public address</Label>
            <Input id="public-url" v-model="publicUrl" :disabled="locked('JOOBQUI_PUBLIC_URL')" required placeholder="https://jobs.example.com" />
            <p class="text-xs text-muted-foreground">The https address people open the console at. JoobQ sends you back here after you sign in, and the licence is issued for it.</p>
          </section>
          <p v-if="connectError" class="text-sm text-danger" role="alert">{{ connectError }}</p>
          <Button type="button" :disabled="!status?.connect_available || !publicUrl.trim()" @click="signInWithJoobQ">Sign in with JoobQ</Button>
          <p class="text-xs text-muted-foreground">You need to be an admin of an organization at app.joobq.io; a free account is enough. No licence key to copy: the server fetches it.</p>
        </div>

        <form v-else-if="status" class="grid gap-5" @submit.prevent="finish">
          <p v-if="status.connected" class="flex items-center gap-2 rounded border border-success/40 p-3 text-sm" role="status">
            <CheckCircle2 class="size-4 shrink-0 text-success" /> Connected to JoobQ ({{ status.connected.tier }} licence) for {{ status.connected.origin }}.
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
