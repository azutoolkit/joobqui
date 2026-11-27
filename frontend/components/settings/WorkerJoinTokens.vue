<script setup lang="ts">
import { Copy, Plus, Server } from 'lucide-vue-next'
import { toast } from 'vue-sonner'
import type { WorkerJoinToken } from '~/types/workerJoin'
import { formatDateTime, formatRelative } from '~/utils/format'
import { DEFAULT_JOIN_DAYS, joinCommand, joinExpiry, validJoinDays } from '~/utils/workerJoin'

/**
 * Settings → Workers: join tokens for `joobqui-selfhosted --worker` processes started elsewhere. A worker started with
 * the server's address and a token fetches its Redis connection, payload keys and licence from this server and follows
 * them. The token is shown once, in the dialog after creating it, and nowhere else.
 */
const api = () => useJoobqApi()
const now = useClock()

const tokens = ref<WorkerJoinToken[]>([])
const loaded = ref(false)
const failed = ref<string | null>(null)
const name = ref('')
const days = ref(DEFAULT_JOIN_DAYS)
const never = ref(false)
const creating = ref(false)
const created = ref<{ secret: string; url: string } | null>(null)

const nameValid = computed(() => /^[\w .@-]{1,64}$/.test(name.value.trim()))
const daysValid = computed(() => never.value || (days.value.trim() !== '' && validJoinDays(days.value)))
const canCreate = computed(() => nameValid.value && daysValid.value && !creating.value)
const command = computed(() => (created.value ? joinCommand(created.value.url, created.value.secret) : ''))

async function load() {
  try {
    tokens.value = await api().workerJoin.list()
    failed.value = null
  } catch (e) {
    failed.value = e instanceof Error ? e.message : 'Could not load the join tokens.'
  } finally {
    loaded.value = true
  }
}
onMounted(load)

async function create() {
  creating.value = true
  try {
    const made = await api().workerJoin.create({ name: name.value.trim(), ...joinExpiry(days.value, never.value) })
    tokens.value = [made.token, ...tokens.value]
    created.value = { secret: made.secret, url: made.url ?? window.location.origin }
    name.value = ''
    days.value = DEFAULT_JOIN_DAYS
    never.value = false
  } catch (e) {
    toastFailure('Could not create the join token', e)
  } finally {
    creating.value = false
  }
}

async function revoke(token: WorkerJoinToken) {
  try {
    const done = await api().workerJoin.revoke(token.id)
    tokens.value = tokens.value.map((t) => (t.id === done.id ? done : t))
    toast.success(`Revoked ${token.name}: its workers stop within about a minute and a half`)
  } catch (e) {
    toastFailure(`Could not revoke ${token.name}`, e)
  }
}

async function copy(text: string) {
  try {
    await navigator.clipboard.writeText(text)
    toast.success('Copied')
  } catch {
    toast.error('Could not copy; select the text and copy it by hand')
  }
}
const statusVariant = (s: WorkerJoinToken['status']) => (s === 'active' ? 'success' : s === 'expired' ? 'warning' : 'danger')
</script>

<template>
  <Card data-testid="worker-join-card">
    <CardHeader>
      <CardTitle class="flex items-center gap-2"><Server class="size-4" aria-hidden="true" /> Workers</CardTitle>
    </CardHeader>
    <CardContent class="space-y-3 text-sm">
      <p class="text-muted-foreground">
        A join token lets a <code class="font-mono">joobqui-selfhosted --worker</code> started anywhere get its configuration from this server:
        the Redis connection, the job payload keys and the licence. It needs no data volume and no database, follows changes made here, and stops when its token is revoked.
        Treat a token like the Redis password: after revoking a leaked one, change the Redis password and the payload keys.
      </p>
      <form class="flex flex-wrap items-end gap-3" @submit.prevent="canCreate && create()">
        <div class="space-y-1.5"><Label for="join-name">Name</Label><Input id="join-name" v-model="name" class="w-56" maxlength="64" placeholder="edge-eu-1" autocomplete="off" /></div>
        <div class="space-y-1.5"><Label for="join-days">Expires in (days)</Label><Input id="join-days" v-model="days" class="w-32" inputmode="numeric" :disabled="never" :aria-invalid="!daysValid" /></div>
        <label class="flex h-9 items-center gap-2"><Checkbox v-model="never" aria-label="The token never expires" /> <span>Never expires</span></label>
        <Button type="submit" :disabled="!canCreate"><Plus /> Create join token</Button>
      </form>
      <p v-if="failed" class="text-danger" role="alert">{{ failed }} <Button size="sm" variant="outline" class="ml-2" @click="load">Retry</Button></p>
      <div class="overflow-x-auto rounded-lg border">
        <Table>
          <TableHeader>
            <TableRow class="hover:bg-transparent"><TableHead>Name</TableHead><TableHead>Status</TableHead><TableHead>Expires</TableHead><TableHead>Last used</TableHead><TableHead class="w-24"><span class="sr-only">Actions</span></TableHead></TableRow>
          </TableHeader>
          <TableBody>
            <template v-if="!loaded"><TableRow v-for="i in 2" :key="i"><TableCell v-for="j in 5" :key="j"><Skeleton class="h-5 w-full" /></TableCell></TableRow></template>
            <TableRow v-for="t in tokens" v-else :key="t.id" :data-testid="`join-token-${t.id}`">
              <TableCell><div class="font-medium">{{ t.name }}</div><div class="text-xs text-muted-foreground"><code class="font-mono">jq_join_{{ t.hint }}…</code> by {{ t.created_by }}</div></TableCell>
              <TableCell><Badge :variant="statusVariant(t.status)">{{ t.status }}</Badge></TableCell>
              <TableCell class="text-muted-foreground">{{ t.expires_at ? formatDateTime(t.expires_at) : 'never' }}</TableCell>
              <TableCell class="text-muted-foreground">
                <template v-if="t.last_used_at">{{ formatRelative(t.last_used_at, now) }}<div v-if="t.last_used_from" class="text-xs">from {{ t.last_used_from }}</div></template>
                <template v-else>never</template>
              </TableCell>
              <TableCell class="text-right">
                <AlertDialog>
                  <AlertDialogTrigger as-child><Button size="sm" variant="outline" :disabled="t.status === 'revoked'">Revoke</Button></AlertDialogTrigger>
                  <AlertDialogContent>
                    <AlertDialogHeader><AlertDialogTitle>Revoke {{ t.name }}?</AlertDialogTitle><AlertDialogDescription>Every worker using this token stops within about a minute and a half (it finishes its running jobs first) and cannot start again with it. This cannot be undone, and it is recorded in the audit log.</AlertDialogDescription></AlertDialogHeader>
                    <AlertDialogFooter><AlertDialogCancel>Keep it</AlertDialogCancel><AlertDialogAction @click="revoke(t)">Revoke</AlertDialogAction></AlertDialogFooter>
                  </AlertDialogContent>
                </AlertDialog>
              </TableCell>
            </TableRow>
          </TableBody>
        </Table>
        <EmptyState v-if="loaded && tokens.length === 0" class="m-4" :icon="Server" title="No join tokens yet" description="Workers that share this server's data volume and environment need none." />
      </div>
    </CardContent>
  </Card>

  <Dialog :open="created !== null" @update:open="(v) => !v && (created = null)">
    <DialogContent class="sm:max-w-2xl">
      <DialogHeader>
        <DialogTitle>Start a worker with this token</DialogTitle>
        <DialogDescription>This is the only time the token is shown. Run the command where the worker should run (set JOOBQUI_SELF_HOSTED_IMAGE to your licensed image); the token can also be given in a file with JOOBQUI_JOIN_TOKEN_FILE.</DialogDescription>
      </DialogHeader>
      <pre class="overflow-x-auto rounded-lg border bg-muted p-3 font-mono text-xs outline-none focus-visible:ring-2 focus-visible:ring-ring" tabindex="0" role="region" aria-label="Command that starts the worker" data-testid="join-command">{{ command }}</pre>
      <code class="block break-all rounded-lg border bg-muted p-3 font-mono text-xs" data-testid="new-join-token">{{ created?.secret }}</code>
      <DialogFooter>
        <Button variant="outline" @click="copy(created?.secret ?? '')"><Copy /> Copy token</Button>
        <Button variant="outline" @click="copy(command)"><Copy /> Copy command</Button>
        <Button @click="created = null">Done</Button>
      </DialogFooter>
    </DialogContent>
  </Dialog>
</template>
