<script setup lang="ts">
import { Lock, PlugZap, RefreshCw, Send } from 'lucide-vue-next'
import { toast } from 'vue-sonner'
import type { SettingTest, SettingTestKind, SettingsChange, SettingsList } from '~/types/settings'
import { auditStreaming, changeFor, fieldErrors, groupSettings, shownValue, testValues, testsFor, type SettingsDraft } from '~/utils/settings'

/**
 * The self-hosted server's settings (admins only). Every group stays mounted, so what was typed in one survives a visit
 * to another; *section* (a group id, or `licence`) is the one shown. The page's navigation is told the groups and how
 * many unsaved changes each holds.
 */
const props = defineProps<{ section: string }>()
const emit = defineEmits<{ groups: [groups: { id: string; label: string; dirty: number }[]] }>()
const { isAdmin } = useRole()
const { supports } = useCapabilities()
const api = () => useJoobqApi()
const now = useClock()

const list = ref<SettingsList | null>(null)
const failed = ref<string | null>(null)
const draft = reactive<SettingsDraft>({})
const errors = ref<Record<string, string>>({})
const saving = ref<string | null>(null)
const tests = reactive<Record<string, SettingTest | 'running'>>({})
const mailTo = ref('')
const restarting = ref(false)

const groups = computed(() => (list.value ? groupSettings(list.value) : []))
// Without an Enterprise licence the Audit streaming group is read-only; a destination saved earlier can still be removed.
const audit = computed(() => auditStreaming(supports('siem_streaming'), groups.value.find((g) => g.id === 'audit')?.items ?? []))

async function load() {
  try {
    list.value = await api().settings.list()
    failed.value = null
  } catch (e) {
    failed.value = e instanceof Error ? e.message : 'Could not load the settings.'
  }
}
onMounted(() => isAdmin.value && load())
watch(isAdmin, (admin) => admin && !list.value && load())

function set(name: string, value: string) {
  draft[name] = value
  delete errors.value[name]
}
function reset(name: string) {
  if (name in draft) delete draft[name]
  else draft[name] = null
  delete errors.value[name]
}

function discard(group: string) {
  for (const item of groups.value.find((g) => g.id === group)?.items ?? []) {
    delete draft[item.name]
    delete errors.value[item.name]
  }
}

const changeOf = (group: string) => changeFor(groups.value.find((g) => g.id === group)?.items ?? [], draft)
watchEffect(() => emit('groups', groups.value.map((g) => ({ id: g.id, label: g.label, dirty: Object.keys(changeOf(g.id)).length }))))

// A new PostgreSQL URL points the server at another database: asked for explicitly (`confirm`).
const databaseChange = ref<string | null>(null)

async function save(group: string, confirm = false) {
  const change = changeOf(group)
  if (Object.keys(change).length === 0) return
  if ('DATABASE_URL' in change && !confirm) {
    databaseChange.value = group
    return
  }
  saving.value = group
  try {
    list.value = await api().settings.update(change, confirm)
    for (const name of Object.keys(change)) delete draft[name]
    const live = list.value.items.filter((i) => i.name in change && i.apply === 'live').length
    toast.success(live === Object.keys(change).length ? 'Saved; it applies within seconds.' : 'Saved. Restart to apply the changes marked "restart to apply".')
  } catch (e) {
    errors.value = { ...errors.value, ...fieldErrors(e) }
    if (Object.keys(fieldErrors(e)).length === 0) toastFailure('Could not save the settings', e)
  } finally {
    saving.value = null
  }
}

async function clearAudit(change: SettingsChange) {
  saving.value = 'audit'
  try {
    list.value = await api().settings.update(change)
    toast.success('Removed the saved destination.')
  } catch (e) {
    toastFailure('Could not save the settings', e)
  } finally {
    saving.value = null
  }
}

async function test(group: string, kind: SettingTestKind) {
  tests[kind] = 'running'
  try {
    const items = groups.value.find((g) => g.id === group)?.items ?? []
    tests[kind] = await api().settings.test(kind, testValues(kind, items, draft), kind === 'smtp' ? mailTo.value.trim() : undefined)
  } catch (e) {
    const fields = fieldErrors(e)
    tests[kind] = { ok: false, message: fields.to ? `The address ${fields.to}` : e instanceof Error ? e.message : 'The test failed.' }
  }
}

const TEST_LABEL: Record<SettingTestKind, string> = { redis: 'Test Redis', postgres: 'Test PostgreSQL', smtp: 'Send a test message' }

async function restart() {
  restarting.value = true
  try {
    const before = list.value?.boot_id
    await api().settings.restart()
    toast.info('Restarting this instance…')
    // The server stops, then starts again with the saved settings: wait until an answer comes from the new start.
    let restarted = false
    for (let i = 0; i < 90 && !restarted; i++) {
      await new Promise((r) => setTimeout(r, 1000))
      try {
        const fresh = await api().settings.list()
        if (fresh.boot_id !== before) {
          list.value = fresh
          restarted = true
        }
      } catch {
        // still restarting
      }
    }
    if (restarted) toast.success('Restarted with the saved settings.')
    else toast.warning('The server has not come back yet. Reload the page in a moment.')
  } catch (e) {
    toastFailure('Could not restart', e)
  } finally {
    restarting.value = false
  }
}
</script>

<template>
  <EmptyState v-if="!isAdmin" :icon="Lock" title="Admins only" description="Server settings and the licence need the admin role." />
  <div v-else class="space-y-4">
    <p v-if="failed" class="rounded-lg border border-danger/40 bg-danger/10 p-3 text-sm" role="alert">{{ failed }} <Button size="sm" variant="outline" class="ml-2" @click="load">Retry</Button></p>

    <div v-if="list && list.pending_restart.length" class="flex flex-wrap items-center justify-between gap-3 rounded-xl border border-warning/40 bg-warning/10 p-4" role="status" data-testid="restart-banner">
      <div class="space-y-1 text-sm">
        <p class="font-medium">Restart to apply</p>
        <p class="text-muted-foreground">Saved, but this instance still runs with the earlier values of: {{ list.pending_restart.map((p) => p.label).join(', ') }}. Other instances show this too until they restart.</p>
      </div>
      <AlertDialog>
        <AlertDialogTrigger as-child><Button :disabled="restarting"><RefreshCw :class="restarting ? 'animate-spin' : ''" /> {{ restarting ? 'Restarting…' : 'Restart' }}</Button></AlertDialogTrigger>
        <AlertDialogContent>
          <AlertDialogHeader>
            <AlertDialogTitle>Restart this instance?</AlertDialogTitle>
            <AlertDialogDescription>It stops taking requests, lets the ones in flight finish, hands running jobs back, and starts again with the saved settings. The console reconnects on its own in a few seconds.</AlertDialogDescription>
          </AlertDialogHeader>
          <AlertDialogFooter><AlertDialogCancel>Not now</AlertDialogCancel><AlertDialogAction @click="restart">Restart</AlertDialogAction></AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
    </div>
    <div v-if="list && list.not_applied.length" class="space-y-1 rounded-xl border border-danger/40 bg-danger/10 p-4 text-sm" role="alert" data-testid="not-applied-banner">
      <p class="font-medium">Saved settings this start left out</p>
      <p class="text-muted-foreground">With them the server would not have started, so it runs without them. Fix them below, then restart.</p>
      <ul class="list-disc pl-5">
        <li v-for="n in list.not_applied" :key="n.name"><code class="font-mono text-xs">{{ n.name }}</code>: {{ n.effect }} ({{ n.reason }})</li>
      </ul>
    </div>
    <p v-if="list && list.unreadable.length" class="rounded-lg border border-warning/40 bg-warning/10 p-3 text-sm" role="alert">
      These saved secrets cannot be opened with the current secrets key and read as not set: {{ list.unreadable.join(', ') }}. Enter them again.
    </p>

    <LicenceCard v-show="section === 'licence'" @changed="load" />

    <AlertDialog :open="databaseChange !== null" @update:open="(v: boolean) => !v && (databaseChange = null)">
      <AlertDialogContent>
        <AlertDialogHeader>
          <AlertDialogTitle>Point the server at another database?</AlertDialogTitle>
          <AlertDialogDescription>
            After the restart the server keeps its accounts, tokens, audit log, notification channels and these settings in the new
            database. An empty database has none of them: nobody could sign in until an account is made from the command line. The
            connection is tested before it is saved.
          </AlertDialogDescription>
        </AlertDialogHeader>
        <AlertDialogFooter>
          <AlertDialogCancel>Keep the current database</AlertDialogCancel>
          <AlertDialogAction @click="() => { const g = databaseChange!; databaseChange = null; save(g, true) }">Use the new database</AlertDialogAction>
        </AlertDialogFooter>
      </AlertDialogContent>
    </AlertDialog>

    <template v-if="list">
      <Card v-for="g in groups" v-show="section === g.id" :key="g.id" :data-testid="`settings-group-${g.id}`">
        <CardHeader class="space-y-1">
          <CardTitle>{{ g.label }}</CardTitle>
          <p v-if="g.critical" class="text-xs text-muted-foreground">Changes here are recorded in the audit log before they are made.</p>
        </CardHeader>
        <CardContent>
          <div v-if="g.id === 'audit' && !audit.editable" class="space-y-3 rounded-lg border p-3 text-sm text-muted-foreground" data-testid="audit-streaming-locked">
            <p>{{ audit.message }}</p>
            <p v-if="audit.environment" data-testid="audit-streaming-environment">The destination is set by the environment; remove it there.</p>
            <Button v-if="audit.clear" size="sm" variant="outline" :disabled="saving === 'audit'" data-testid="audit-streaming-clear" @click="clearAudit(audit.clear)">Remove the saved destination</Button>
          </div>
          <form v-else novalidate @submit.prevent="save(g.id)">
            <SettingField v-for="item in g.items" :key="item.name" :item="item" :model-value="shownValue(item, draft)" :touched="item.name in draft"
              :error="errors[item.name]" :now="now" @update:model-value="(v) => set(item.name, v)" @reset="reset(item.name)" />
            <div class="flex flex-wrap items-center gap-2 pt-4">
              <Button type="submit" :disabled="saving === g.id || Object.keys(changeOf(g.id)).length === 0">{{ saving === g.id ? 'Saving…' : 'Save' }}</Button>
              <Button v-if="Object.keys(changeOf(g.id)).length" type="button" variant="ghost" :disabled="saving === g.id" @click="discard(g.id)">Discard changes</Button>
              <template v-for="kind in testsFor(g.id)" :key="kind">
                <Input v-if="kind === 'smtp'" v-model="mailTo" class="w-60" type="email" placeholder="send it to you@example.com" aria-label="Test message address" />
                <Button type="button" variant="outline" :disabled="tests[kind] === 'running'" @click="test(g.id, kind)">
                  <Send v-if="kind === 'smtp'" /><PlugZap v-else /> {{ TEST_LABEL[kind] }}
                </Button>
              </template>
            </div>
            <p v-for="kind in testsFor(g.id)" v-show="tests[kind] && tests[kind] !== 'running'" :key="`r-${kind}`" class="pt-2 text-sm" role="status"
              :class="tests[kind] && tests[kind] !== 'running' && (tests[kind] as SettingTest).ok ? 'text-success' : 'text-danger'" :data-testid="`test-${kind}`">
              {{ TEST_LABEL[kind] }}: {{ tests[kind] && tests[kind] !== 'running' ? (tests[kind] as SettingTest).message : '' }}
            </p>
          </form>
        </CardContent>
      </Card>
    </template>
    <Skeleton v-else-if="!failed && section !== 'licence'" class="h-48 w-full" />
  </div>
</template>
