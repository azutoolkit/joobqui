<script setup lang="ts">
import { ExternalLink, Link2, Unplug } from 'lucide-vue-next'
import { toast } from 'vue-sonner'
import { ApiError } from '~/types/api'
import type { Licence, Reconnect } from '~/types/settings'
import { formatRelative } from '~/utils/format'

/** The licence this server runs under, and the way to connect it again or disconnect it (admins). */
const emit = defineEmits<{ changed: [] }>()
const api = () => useJoobqApi()
const now = useClock()

const licence = ref<Licence | null>(null)
const failed = ref<string | null>(null)
const busy = ref(false)
const reconnect = ref<Reconnect | null>(null)
const forceOffered = ref(false)
let timer: ReturnType<typeof setInterval> | null = null

async function load() {
  try {
    licence.value = await api().settings.licence()
    reconnect.value = licence.value.reconnect
    failed.value = null
    if (reconnect.value?.status === 'pending') poll()
  } catch (e) {
    failed.value = e instanceof Error ? e.message : 'Could not load the licence.'
  }
}
onMounted(load)
onBeforeUnmount(() => timer && clearInterval(timer))

function poll() {
  if (timer) return
  timer = setInterval(async () => {
    try {
      reconnect.value = await api().settings.reconnectStatus()
    } catch {
      return
    }
    if (reconnect.value.status !== 'pending') {
      clearInterval(timer!)
      timer = null
      if (reconnect.value.status === 'connected') {
        // The server restarts itself with the new licence (its old credentials stopped working): wait until it is back.
        toast.success('Connected to JoobQ. The server restarts to use the new licence…')
        await waitForRestart()
      }
      await load()
      emit('changed')
    }
  }, 2000)
}

async function waitForRestart() {
  for (let i = 0; i < 60; i++) {
    await new Promise((r) => setTimeout(r, 1000))
    try {
      const fresh = await api().settings.licence()
      if (!fresh.restart_pending) return
    } catch {
      // restarting
    }
  }
}

async function startReconnect() {
  busy.value = true
  try {
    reconnect.value = await api().settings.reconnect()
    poll()
  } catch (e) {
    toastFailure('Could not start connecting to JoobQ', e)
  } finally {
    busy.value = false
  }
}

async function disconnect(force = false) {
  busy.value = true
  try {
    licence.value = await api().settings.disconnect(force)
    forceOffered.value = false
    toast.success('Disconnected from JoobQ. Connect again, or restart to open the setup page.')
    emit('changed')
  } catch (e) {
    if (e instanceof ApiError && (e.details as { force_available?: boolean } | undefined)?.force_available) forceOffered.value = true
    toastFailure('Could not disconnect', e)
  } finally {
    busy.value = false
  }
}
</script>

<template>
  <Card data-testid="licence-card">
    <CardHeader><CardTitle>Licence</CardTitle></CardHeader>
    <CardContent class="space-y-3 text-sm">
      <p v-if="failed" class="text-danger" role="alert">{{ failed }}</p>
      <template v-else-if="licence">
        <div class="flex flex-wrap items-center gap-2">
          <Badge v-if="licence.trial" :variant="licence.trial.ended ? 'danger' : 'warning'" data-testid="licence-trial">{{ licence.trial.ended ? 'trial ended' : 'trial' }}</Badge>
          <Badge v-else :variant="licence.connected ? (licence.eligible === false ? 'warning' : 'success') : 'danger'">{{ licence.connected ? (licence.status ?? 'connected') : 'not connected' }}</Badge>
          <Badge v-if="licence.tier" variant="muted" class="uppercase">{{ licence.tier }} tier</Badge>
          <Badge v-if="licence.restart_pending" variant="warning">restart to apply</Badge>
        </div>
        <dl v-if="licence.connected" class="grid gap-x-6 gap-y-1 sm:grid-cols-[max-content_1fr]">
          <dt class="text-muted-foreground">Organization</dt><dd>{{ licence.organization_name ?? licence.organization_id ?? '—' }}</dd>
          <dt class="text-muted-foreground">Deployment</dt><dd class="font-mono text-xs">{{ licence.deployment_id ?? '—' }}</dd>
          <dt class="text-muted-foreground">Address</dt><dd>{{ licence.origin ?? '—' }}</dd>
          <dt class="text-muted-foreground">Last check-in</dt><dd>{{ licence.last_check_in ? formatRelative(licence.last_check_in, now) : 'not yet' }}</dd>
          <dt class="text-muted-foreground">Signed check-ins</dt><dd>{{ licence.signed_check_ins ? 'yes (installation key)' : 'no' }}</dd>
        </dl>
        <p v-else-if="licence.trial && !licence.trial.ended" class="text-muted-foreground">This server runs on your organization's trial key until {{ new Date(licence.trial.expires_at).toLocaleDateString(undefined, { year: 'numeric', month: 'long', day: 'numeric' }) }}, without connecting to JoobQ. Connect it to a paid licence below to keep the console after that; your data and settings stay.</p>
        <p v-else-if="licence.trial" class="text-muted-foreground">The trial ended on {{ new Date(licence.trial.expires_at).toLocaleDateString(undefined, { year: 'numeric', month: 'long', day: 'numeric' }) }}. The console is locked and new JoobQ Pro work is refused; workers keep running plain jobs. Connect this server to a paid licence below to open it again.</p>
        <p v-else class="text-muted-foreground">This server has no licence. Connect it to your JoobQ organization; until then the console stays unlicensed, and a restart opens the setup page.</p>

        <div v-if="reconnect && reconnect.status === 'pending'" class="space-y-2 rounded-lg border bg-muted/40 p-3" data-testid="reconnect-code">
          <p>Open <a :href="reconnect.verification_uri_complete" target="_blank" rel="noopener" class="font-medium underline">{{ reconnect.verification_uri }} <ExternalLink class="inline size-3" aria-hidden="true" /></a>, signed in as an admin of your organization, and enter:</p>
          <p class="font-mono text-2xl tracking-widest">{{ reconnect.user_code }}</p>
          <p class="text-xs text-muted-foreground">Waiting for approval… The code works once and expires in {{ Math.ceil(reconnect.expires_in / 60) }} minutes.</p>
        </div>
        <p v-else-if="reconnect && reconnect.status !== 'connected'" class="text-warning">Connecting ended: {{ reconnect.status }}{{ reconnect.error ? ` (${reconnect.error})` : '' }}. Get a new code.</p>

        <div class="flex flex-wrap gap-2">
          <Button variant="outline" :disabled="busy" @click="startReconnect"><Link2 /> {{ licence.connected ? 'Reconnect' : 'Connect' }}</Button>
          <AlertDialog v-if="licence.connected">
            <AlertDialogTrigger as-child><Button variant="outline" :disabled="busy"><Unplug /> Disconnect</Button></AlertDialogTrigger>
            <AlertDialogContent>
              <AlertDialogHeader>
                <AlertDialogTitle>Disconnect this server from JoobQ?</AlertDialogTitle>
                <AlertDialogDescription>The server is disabled on the JoobQ portal and its licence is removed here: the console stops being licensed. Connect it again with a new code. This is recorded in the audit log.</AlertDialogDescription>
              </AlertDialogHeader>
              <AlertDialogFooter><AlertDialogCancel>Keep it connected</AlertDialogCancel><AlertDialogAction @click="disconnect()">Disconnect</AlertDialogAction></AlertDialogFooter>
            </AlertDialogContent>
          </AlertDialog>
          <Button v-if="forceOffered" variant="destructive" :disabled="busy" @click="disconnect(true)">Remove the licence anyway</Button>
        </div>
      </template>
      <Skeleton v-else class="h-24 w-full" />
    </CardContent>
  </Card>
</template>
