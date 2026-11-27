<script setup lang="ts">
import { Copy, KeyRound, Lock, Plus, Users } from 'lucide-vue-next'
import { toast } from 'vue-sonner'
import type { ApiToken, Member } from '~/types/admin'
import type { Role } from '~/types/api'
import { formatDateTime, formatRelative } from '~/utils/format'

const sharedIdentity = useSharedIdentity()

useHead({ title: 'Access · JoobQ Console' })
const { isAdmin } = useRole()
const api = () => useJoobqApi()
const now = useClock()
const ROLES: Role[] = ['viewer', 'operator', 'admin']

const members = ref<Member[]>([])
const tokens = ref<ApiToken[]>([])
const loaded = ref(false)
const failed = ref<string | null>(null)

async function load() {
  if (sharedIdentity.live) return
  failed.value = null
  try {
    const [people, keys] = await Promise.all([api().admin.users.list(), api().admin.tokens.list()])
    members.value = people.items
    tokens.value = keys.items
  } catch (e) {
    failed.value = e instanceof Error ? e.message : 'Could not load.'
  } finally {
    loaded.value = true
  }
}
onMounted(() => isAdmin.value && load())
watch(isAdmin, (admin) => admin && !loaded.value && load())
watch(() => sharedIdentity.live, (live) => !live && isAdmin.value && load())

function replace<T extends { id: number }>(list: Ref<T[]>, row: T) {
  list.value = list.value.map((r) => (r.id === row.id ? row : r))
}

async function change(member: Member, work: () => Promise<Member>, done: string) {
  try {
    replace(members, await work())
    toast.success(`${member.email}: ${done}`)
  } catch (e) {
    toastFailure(`Could not change ${member.email}`, e)
    await load() // show what the server really has
  }
}
const setRole = (m: Member, value: unknown) => change(m, () => api().admin.users.setRole(m.id, value as Role), `now ${value}; their sessions ended`)
async function resetMfa(m: Member) {
  try {
    const done = await api().admin.users.resetMfa(m.id)
    if (done.sessions_ended) toast.success(`${m.email}: two-factor authentication removed; their sessions ended`)
    else toast.warning(`${m.email}: two-factor authentication removed, but their sessions could not be ended`)
  } catch (e) {
    toastFailure(`Could not reset two-factor authentication for ${m.email}`, e)
  }
}
const setActive = (m: Member, active: boolean) => change(m, () => api().admin.users.setActive(m.id, active), active ? 'activated' : 'deactivated; their sessions ended')

// Tokens: the secret is shown once, in this dialog, and nowhere else.
const name = ref('')
const role = ref<Role>('viewer')
const days = ref('')
const creating = ref(false)
const secret = ref<string | null>(null)
const daysValid = computed(() => days.value.trim() === '' || (/^\d+$/.test(days.value.trim()) && +days.value >= 1 && +days.value <= 3650))
// The server's rule: 1 to 64 letters, digits, underscores, spaces, dots, @ or hyphens.
const nameValid = computed(() => /^[\w .@-]{1,64}$/.test(name.value.trim()))
const canCreate = computed(() => nameValid.value && daysValid.value && !creating.value)

async function create() {
  creating.value = true
  try {
    const made = await api().admin.tokens.create({ name: name.value.trim(), role: role.value, ...(days.value.trim() ? { expires_in_days: +days.value } : {}) })
    tokens.value = [made.token, ...tokens.value]
    secret.value = made.secret
    name.value = ''
    days.value = ''
  } catch (e) {
    toastFailure('Could not create the token', e)
  } finally {
    creating.value = false
  }
}
async function revoke(token: ApiToken) {
  try {
    replace(tokens, await api().admin.tokens.revoke(token.id))
    toast.success(`Revoked ${token.name}`)
  } catch (e) {
    toastFailure(`Could not revoke ${token.name}`, e)
  }
}
async function copy() {
  try {
    await navigator.clipboard.writeText(secret.value ?? '')
    toast.success('Copied')
  } catch {
    toast.error('Could not copy; select the token and copy it by hand')
  }
}
const statusVariant = (s: ApiToken['status']) => (s === 'active' ? 'success' : s === 'expired' ? 'warning' : 'danger')
</script>

<template>
  <SharedIdentityPanel v-if="sharedIdentity.live" title="Access" :issuer="sharedIdentity.issuer.value" :error="sharedIdentity.error.value" />
  <template v-else>
  <PageHeader title="Access" description="Who can sign in, and the API tokens scripts use." />

  <EmptyState v-if="!isAdmin" :icon="Lock" title="Admins only" description="Managing users and API tokens needs the admin role." />
  <template v-else>
    <p v-if="failed" class="rounded-lg border border-danger/40 bg-danger/10 p-3 text-sm" role="alert">{{ failed }} <Button size="sm" variant="outline" class="ml-2" @click="load">Retry</Button></p>

    <section aria-labelledby="users-h" class="space-y-2">
      <h2 id="users-h" class="flex items-center gap-2 text-base font-semibold"><Users class="size-4" aria-hidden="true" /> Users</h2>
      <Card class="py-0">
        <Table>
          <TableHeader>
            <TableRow class="hover:bg-transparent"><TableHead>Account</TableHead><TableHead>Role</TableHead><TableHead>Status</TableHead><TableHead class="text-right">Created</TableHead><TableHead class="w-56"><span class="sr-only">Actions</span></TableHead></TableRow>
          </TableHeader>
          <TableBody>
            <template v-if="!loaded"><TableRow v-for="i in 3" :key="i"><TableCell v-for="j in 5" :key="j"><Skeleton class="h-5 w-full" /></TableCell></TableRow></template>
            <TableRow v-for="m in members" v-else :key="m.id">
              <TableCell><div class="font-medium">{{ m.email }}</div><div class="text-xs text-muted-foreground">{{ m.username }}</div></TableCell>
              <TableCell>
                <Select :model-value="m.role" @update:model-value="(v) => v !== m.role && setRole(m, v)">
                  <SelectTrigger class="w-32" :aria-label="`Role of ${m.email}`"><SelectValue /></SelectTrigger>
                  <SelectContent><SelectItem v-for="r in ROLES" :key="r" :value="r">{{ r }}</SelectItem></SelectContent>
                </Select>
              </TableCell>
              <TableCell><Badge :variant="m.active ? 'success' : 'secondary'">{{ m.active ? 'active' : 'deactivated' }}</Badge></TableCell>
              <TableCell class="text-right text-muted-foreground">{{ formatRelative(m.created_at, now) }}</TableCell>
              <TableCell class="space-x-2 text-right">
                <AlertDialog>
                  <AlertDialogTrigger as-child><Button size="sm" variant="outline">Reset 2FA</Button></AlertDialogTrigger>
                  <AlertDialogContent>
                    <AlertDialogHeader><AlertDialogTitle>Reset two-factor authentication for {{ m.email }}?</AlertDialogTitle><AlertDialogDescription>Their authenticator and recovery codes stop working and their sessions end. A role that must have two-factor authentication sets it up again at the next sign-in. This is recorded in the audit log.</AlertDialogDescription></AlertDialogHeader>
                    <AlertDialogFooter><AlertDialogCancel>Keep it</AlertDialogCancel><AlertDialogAction @click="resetMfa(m)">Reset</AlertDialogAction></AlertDialogFooter>
                  </AlertDialogContent>
                </AlertDialog>
                <Button size="sm" variant="outline" @click="setActive(m, !m.active)">{{ m.active ? 'Deactivate' : 'Activate' }}</Button>
              </TableCell>
            </TableRow>
          </TableBody>
        </Table>
      </Card>
      <p class="text-xs text-muted-foreground">Changing a role or deactivating an account signs that person out everywhere. The last active admin cannot be demoted or deactivated.</p>
    </section>

    <section aria-labelledby="tokens-h" class="space-y-2">
      <h2 id="tokens-h" class="flex items-center gap-2 text-base font-semibold"><KeyRound class="size-4" aria-hidden="true" /> API tokens</h2>
      <form class="flex flex-wrap items-end gap-3 rounded-lg border p-4" @submit.prevent="canCreate && create()">
        <div class="space-y-1.5"><Label for="token-name">Name</Label><Input id="token-name" v-model="name" class="w-56" maxlength="100" placeholder="ci-deploys" autocomplete="off" /></div>
        <div class="space-y-1.5">
          <Label for="token-role">Role</Label>
          <Select v-model="role"><SelectTrigger id="token-role" class="w-32"><SelectValue /></SelectTrigger><SelectContent><SelectItem v-for="r in ROLES" :key="r" :value="r">{{ r }}</SelectItem></SelectContent></Select>
        </div>
        <div class="space-y-1.5"><Label for="token-days">Expires in (days)</Label><Input id="token-days" v-model="days" class="w-32" inputmode="numeric" placeholder="never" :aria-invalid="!daysValid" /></div>
        <Button type="submit" :disabled="!canCreate"><Plus /> Create token</Button>
      </form>
      <Card class="py-0">
        <Table>
          <TableHeader>
            <TableRow class="hover:bg-transparent"><TableHead>Name</TableHead><TableHead>Role</TableHead><TableHead>Status</TableHead><TableHead>Expires</TableHead><TableHead>Last used</TableHead><TableHead class="w-24"><span class="sr-only">Actions</span></TableHead></TableRow>
          </TableHeader>
          <TableBody>
            <TableRow v-for="t in tokens" :key="t.id">
              <TableCell><div class="font-medium">{{ t.name }}</div><div class="text-xs text-muted-foreground">by {{ t.created_by }}</div></TableCell>
              <TableCell>{{ t.role }}</TableCell>
              <TableCell><Badge :variant="statusVariant(t.status)">{{ t.status }}</Badge></TableCell>
              <TableCell class="text-muted-foreground">{{ t.expires_at ? formatDateTime(t.expires_at) : 'never' }}</TableCell>
              <TableCell class="text-muted-foreground">{{ t.last_used_at ? formatRelative(t.last_used_at, now) : 'never' }}</TableCell>
              <TableCell class="text-right">
                <AlertDialog>
                  <AlertDialogTrigger as-child><Button size="sm" variant="outline" :disabled="t.status === 'revoked'">Revoke</Button></AlertDialogTrigger>
                  <AlertDialogContent>
                    <AlertDialogHeader><AlertDialogTitle>Revoke {{ t.name }}?</AlertDialogTitle><AlertDialogDescription>Anything using this token stops working at once. This cannot be undone.</AlertDialogDescription></AlertDialogHeader>
                    <AlertDialogFooter><AlertDialogCancel>Keep it</AlertDialogCancel><AlertDialogAction @click="revoke(t)">Revoke</AlertDialogAction></AlertDialogFooter>
                  </AlertDialogContent>
                </AlertDialog>
              </TableCell>
            </TableRow>
          </TableBody>
        </Table>
        <EmptyState v-if="loaded && tokens.length === 0" class="m-4" :icon="KeyRound" title="No tokens yet" description="Tokens set in JOOBQUI_API_TOKENS keep working and are not listed here." />
      </Card>
    </section>

    <Dialog :open="secret !== null" @update:open="(v) => !v && (secret = null)">
      <DialogContent>
        <DialogHeader><DialogTitle>Copy your new token</DialogTitle><DialogDescription>This is the only time it is shown. Store it somewhere safe; if it is lost, revoke it and make another.</DialogDescription></DialogHeader>
        <code class="block break-all rounded-lg border bg-muted p-3 font-mono text-xs" data-testid="new-token">{{ secret }}</code>
        <DialogFooter><Button variant="outline" @click="copy"><Copy /> Copy</Button><Button @click="secret = null">Done</Button></DialogFooter>
      </DialogContent>
    </Dialog>
  </template>
  </template>
</template>
