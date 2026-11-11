<script setup lang="ts">
import { BellRing, Plus, Send, Trash2 } from 'lucide-vue-next'
import { toast } from 'vue-sonner'
import type { AlertSeverity, NotificationChannel } from '~/types/alert'
import { ALERT_SEVERITIES, CHANNEL_KINDS } from '~/types/alert'
import { channelFields, channelInput, channelProblem, emptyChannelForm, formFromChannel, ruleCondition, severityVariant } from '~/utils/alerts'
import { formatRelative } from '~/utils/format'

useHead({ title: 'Alerts · JoobQ Console' })
const store = useAlertStore()
const now = useClock()
const { canOperate, isAdmin, operatorTitle } = useRole()
const { supports } = useCapabilities()
const tab = ref('alerts')

onMounted(() => {
  store.load()
  if (isAdmin.value) store.loadChannels()
})
// The server evaluates rules every 30 s and has no event for alerts, so the page asks again.
useIntervalFn(() => store.load(), 15_000)
watch(isAdmin, (admin) => admin && !store.channelsLoaded && store.loadChannels())

async function attempt(title: string, action: () => Promise<unknown>, done?: string) {
  try {
    await action()
    if (done) toast.success(done)
  } catch (e) {
    toastFailure(title, e)
  }
}

// --- rules
const ruleOpen = ref(false)
const blankRule = () => ({ name: '', metric: 'error_rate_trend', operator: 'greater_than', threshold: '5', severity: 'warning' as AlertSeverity, minutes: '0', description: '' })
const rule = reactive(blankRule())
const ruleReady = computed(() => rule.name.trim() !== '' && rule.threshold.trim() !== '' && Number.isFinite(Number(rule.threshold)) && Number(rule.minutes) >= 0)
async function createRule() {
  await attempt('Could not create the rule', async () => {
    await store.createRule({
      name: rule.name.trim(), metric: rule.metric, operator: rule.operator, threshold: Number(rule.threshold), severity: rule.severity,
      duration_seconds: Math.round(Number(rule.minutes) * 60), description: rule.description.trim() || undefined,
    })
    ruleOpen.value = false
    Object.assign(rule, blankRule())
  }, 'Rule created')
}
const ruleToDelete = ref<string | null>(null)

// --- channels
const channelOpen = ref(false)
const editingId = ref<number | null>(null)
const form = reactive(emptyChannelForm())
const fields = computed(() => channelFields(form.kind))
const problem = computed(() => channelProblem(form, editingId.value !== null))
const saving = ref(false)
function openChannel(channel?: NotificationChannel) {
  editingId.value = channel?.id ?? null
  Object.assign(form, channel ? formFromChannel(channel) : emptyChannelForm())
  channelOpen.value = true
}
async function saveChannel() {
  saving.value = true
  await attempt('Could not save the channel', async () => {
    await store.saveChannel(editingId.value, { ...channelInput(form, editingId.value !== null), name: form.name.trim(), kind: form.kind })
    channelOpen.value = false
  }, 'Channel saved')
  saving.value = false
}
const testing = ref<number | null>(null)
async function testChannel(channel: NotificationChannel) {
  testing.value = channel.id
  try {
    const result = await store.testChannel(channel.id)
    if (result.ok) toast.success(`Test sent to ${channel.name}`)
    else toast.error(`Test to ${channel.name} failed`, { description: result.error ?? undefined })
  } catch (e) {
    toastFailure('Could not send the test', e)
  } finally {
    testing.value = null
  }
}
const channelToDelete = ref<NotificationChannel | null>(null)
const metricLabel = (id: string) => store.options?.metrics.find((m) => m.id === id)?.label ?? id
</script>

<template>
  <template v-if="supports('pro')">
  <PageHeader title="Alerts" :description="store.overview ? `${store.overview.summary.active} firing, ${store.overview.summary.pending} pending, ${store.overview.summary.enabled_rules} of ${store.overview.summary.total_rules} rules on` : 'Rules on the system metrics, and who hears about them.'">
    <Button :disabled="!canOperate" :title="operatorTitle" @click="ruleOpen = true"><Plus /> New rule</Button>
  </PageHeader>
  <p v-if="store.error" class="rounded-lg border border-danger/40 bg-danger/10 px-4 py-3 text-sm text-danger" role="alert">{{ store.error }}</p>

  <Tabs v-model="tab">
    <TabsList aria-label="Alert views">
      <TabsTrigger value="alerts">Alerts <Badge v-if="store.overview?.summary.active" variant="danger" class="ml-1.5">{{ store.overview.summary.active }}</Badge></TabsTrigger>
      <TabsTrigger value="rules">Rules <Badge variant="muted" class="ml-1.5">{{ store.rules.length }}</Badge></TabsTrigger>
      <TabsTrigger value="channels">Channels</TabsTrigger>
    </TabsList>

    <TabsContent value="alerts" class="mt-4 space-y-4">
      <div v-if="!store.loaded" class="grid gap-2"><Skeleton v-for="i in 3" :key="i" class="h-14" /></div>
      <template v-else>
        <EmptyState v-if="store.overview!.active.length === 0" :icon="BellRing" title="Nothing is firing" description="Rules are checked every 30 seconds against the metrics the workers publish." />
        <Card v-else class="py-0">
          <Table>
            <TableHeader><TableRow class="hover:bg-transparent"><TableHead>Alert</TableHead><TableHead>Severity</TableHead><TableHead>Value</TableHead><TableHead>Since</TableHead><TableHead class="text-right">State</TableHead></TableRow></TableHeader>
            <TableBody>
              <TableRow v-for="a in store.overview!.active" :key="a.id">
                <TableCell><div class="font-medium">{{ a.rule_name }}</div><div class="text-xs text-muted-foreground">{{ a.message }}</div></TableCell>
                <TableCell><Badge :variant="severityVariant(a.severity)">{{ a.severity }}</Badge></TableCell>
                <TableCell class="tabular-nums">{{ a.current_value }} <span class="text-muted-foreground">/ {{ a.threshold }}</span></TableCell>
                <TableCell class="text-muted-foreground">{{ formatRelative(a.triggered_at, now) }}</TableCell>
                <TableCell class="text-right">
                  <span v-if="a.status === 'acknowledged'" class="text-xs text-muted-foreground">acknowledged by {{ a.acknowledged_by }}</span>
                  <Button v-else size="sm" variant="outline" :disabled="!canOperate" :title="operatorTitle" @click="attempt('Could not acknowledge', () => store.acknowledge(a.id), 'Acknowledged')">Acknowledge</Button>
                </TableCell>
              </TableRow>
            </TableBody>
          </Table>
        </Card>

        <div v-if="store.overview!.pending.length" class="space-y-1">
          <h2 class="text-sm font-medium">Waiting to fire</h2>
          <ul class="space-y-1 text-sm text-muted-foreground">
            <li v-for="p in store.overview!.pending" :key="p.rule_id">{{ p.rule_name }}: condition met, fires in about {{ Math.ceil(p.remaining_seconds / 60) }} min if it holds (last value {{ p.last_value }}).</li>
          </ul>
        </div>

        <div v-if="store.overview!.recent.length" class="space-y-2">
          <h2 class="text-sm font-medium">Recently resolved</h2>
          <Card class="py-0">
            <Table>
              <TableBody>
                <TableRow v-for="a in store.overview!.recent" :key="a.id">
                  <TableCell class="font-medium">{{ a.rule_name }}</TableCell>
                  <TableCell><Badge :variant="severityVariant(a.severity)">{{ a.severity }}</Badge></TableCell>
                  <TableCell class="text-muted-foreground">fired {{ formatRelative(a.triggered_at, now) }}</TableCell>
                  <TableCell class="text-right text-muted-foreground">resolved {{ a.resolved_at ? formatRelative(a.resolved_at, now) : '' }}</TableCell>
                </TableRow>
              </TableBody>
            </Table>
          </Card>
        </div>
      </template>
    </TabsContent>

    <TabsContent value="rules" class="mt-4 space-y-3">
      <Card class="py-0">
        <Table>
          <TableHeader><TableRow class="hover:bg-transparent"><TableHead>Rule</TableHead><TableHead>Condition</TableHead><TableHead>Severity</TableHead><TableHead class="text-right">On</TableHead><TableHead class="w-12" /></TableRow></TableHeader>
          <TableBody>
            <TableRow v-for="r in store.rules" :key="r.id">
              <TableCell><div class="font-medium">{{ r.name }}</div><div class="text-xs text-muted-foreground">{{ metricLabel(r.metric) }}<template v-if="r.builtin"> · built in</template></div></TableCell>
              <TableCell class="font-mono text-xs">{{ ruleCondition(r) }}</TableCell>
              <TableCell><Badge :variant="severityVariant(r.severity)">{{ r.severity }}</Badge></TableCell>
              <TableCell class="text-right"><Switch :model-value="r.enabled" :disabled="!canOperate" :title="operatorTitle" :aria-label="`${r.name} enabled`" @update:model-value="(v) => attempt('Could not change the rule', () => store.setRuleEnabled(r.id, v))" /></TableCell>
              <TableCell><Button size="icon" variant="ghost" :disabled="!canOperate" :title="operatorTitle ?? `Delete ${r.name}`" :aria-label="`Delete ${r.name}`" @click="ruleToDelete = r.id"><Trash2 /></Button></TableCell>
            </TableRow>
          </TableBody>
        </Table>
      </Card>
      <p class="text-xs text-muted-foreground">Rules apply to the whole system. Rules made here survive a restart; the built-in ones come back as the library defines them, whatever was changed here.</p>
    </TabsContent>

    <TabsContent value="channels" class="mt-4 space-y-3">
      <UnsupportedState v-if="!isAdmin" feature="notification channels (administrators only)" />
      <template v-else>
        <div class="flex justify-end"><Button @click="openChannel()"><Plus /> New channel</Button></div>
        <p v-if="store.channelsError" class="rounded-lg border border-danger/40 bg-danger/10 px-4 py-3 text-sm text-danger" role="alert">{{ store.channelsError }}</p>
        <EmptyState v-if="store.channelsLoaded && store.channels.length === 0" :icon="BellRing" title="No channels" description="Add email, Slack, PagerDuty or a webhook to hear about alerts when they fire and resolve." />
        <Card v-else class="py-0">
          <Table>
            <TableHeader><TableRow class="hover:bg-transparent"><TableHead>Channel</TableHead><TableHead>Sends to</TableHead><TableHead>From</TableHead><TableHead class="text-right">Actions</TableHead></TableRow></TableHeader>
            <TableBody>
              <TableRow v-for="c in store.channels" :key="c.id">
                <TableCell><div class="font-medium">{{ c.name }}</div><div class="text-xs text-muted-foreground">{{ CHANNEL_KINDS.find((k) => k.id === c.kind)?.label }}<template v-if="!c.enabled"> · off</template></div></TableCell>
                <TableCell class="text-muted-foreground">{{ c.email ?? c.url_host }}<Badge v-if="c.has_secret" variant="muted" class="ml-2">key set</Badge></TableCell>
                <TableCell><Badge :variant="severityVariant(c.min_severity)">{{ c.min_severity }}+</Badge></TableCell>
                <TableCell class="text-right">
                  <Button size="sm" variant="outline" :disabled="testing === c.id" @click="testChannel(c)"><Send /> Test</Button>
                  <Button size="sm" variant="ghost" @click="openChannel(c)">Edit</Button>
                  <Button size="icon" variant="ghost" :aria-label="`Delete ${c.name}`" @click="channelToDelete = c"><Trash2 /></Button>
                </TableCell>
              </TableRow>
            </TableBody>
          </Table>
        </Card>
        <p class="text-xs text-muted-foreground">URLs and keys are stored encrypted and never shown again. Webhooks must be https and may not point inside the server's network.</p>
      </template>
    </TabsContent>
  </Tabs>

  <Dialog v-model:open="ruleOpen">
    <DialogContent>
      <DialogHeader><DialogTitle>New alert rule</DialogTitle><DialogDescription>Fires when the metric meets the condition for the whole duration.</DialogDescription></DialogHeader>
      <form class="grid gap-4" @submit.prevent="createRule">
        <div class="grid gap-1.5"><Label for="rule-name">Name</Label><Input id="rule-name" v-model="rule.name" placeholder="Too many errors" required /></div>
        <div class="grid grid-cols-[1fr_auto_6rem] gap-2">
          <div class="grid gap-1.5">
            <Label>Metric</Label>
            <Select v-model="rule.metric"><SelectTrigger aria-label="Metric"><SelectValue /></SelectTrigger><SelectContent><SelectItem v-for="m in store.options?.metrics ?? []" :key="m.id" :value="m.id">{{ m.label }}</SelectItem></SelectContent></Select>
          </div>
          <div class="grid gap-1.5">
            <Label>Is</Label>
            <Select v-model="rule.operator"><SelectTrigger class="w-20" aria-label="Operator"><SelectValue /></SelectTrigger><SelectContent><SelectItem v-for="o in store.options?.operators ?? []" :key="o.id" :value="o.id">{{ o.label }}</SelectItem></SelectContent></Select>
          </div>
          <div class="grid gap-1.5"><Label for="rule-threshold">Value</Label><Input id="rule-threshold" v-model="rule.threshold" inputmode="decimal" required /></div>
        </div>
        <div class="grid grid-cols-2 gap-2">
          <div class="grid gap-1.5"><Label for="rule-minutes">For (minutes)</Label><Input id="rule-minutes" v-model="rule.minutes" inputmode="decimal" /></div>
          <div class="grid gap-1.5">
            <Label>Severity</Label>
            <Select v-model="rule.severity"><SelectTrigger aria-label="Severity"><SelectValue /></SelectTrigger><SelectContent><SelectItem v-for="s in ALERT_SEVERITIES" :key="s" :value="s">{{ s }}</SelectItem></SelectContent></Select>
          </div>
        </div>
        <DialogFooter><Button type="submit" :disabled="!ruleReady">Create rule</Button></DialogFooter>
      </form>
    </DialogContent>
  </Dialog>

  <Dialog v-model:open="channelOpen">
    <DialogContent>
      <DialogHeader><DialogTitle>{{ editingId === null ? 'New channel' : 'Edit channel' }}</DialogTitle><DialogDescription>Alerts are sent when they fire and when they resolve.</DialogDescription></DialogHeader>
      <form class="grid gap-4" @submit.prevent="saveChannel">
        <div class="grid gap-1.5"><Label for="ch-name">Name</Label><Input id="ch-name" v-model="form.name" placeholder="on-call" required /></div>
        <div class="grid grid-cols-2 gap-2">
          <div class="grid gap-1.5">
            <Label>Type</Label>
            <Select v-model="form.kind" :disabled="editingId !== null"><SelectTrigger aria-label="Type"><SelectValue /></SelectTrigger><SelectContent><SelectItem v-for="k in CHANNEL_KINDS" :key="k.id" :value="k.id">{{ k.label }}</SelectItem></SelectContent></Select>
          </div>
          <div class="grid gap-1.5">
            <Label>Severity from</Label>
            <Select v-model="form.min_severity"><SelectTrigger aria-label="Minimum severity"><SelectValue /></SelectTrigger><SelectContent><SelectItem v-for="s in ALERT_SEVERITIES" :key="s" :value="s">{{ s }}</SelectItem></SelectContent></Select>
          </div>
        </div>
        <div v-if="fields.email" class="grid gap-1.5"><Label for="ch-email">Email address</Label><Input id="ch-email" v-model="form.email" type="email" autocomplete="off" required /></div>
        <div v-if="fields.url" class="grid gap-1.5">
          <Label for="ch-url">Webhook URL<template v-if="!fields.urlRequired"> (optional)</template></Label>
          <Input id="ch-url" v-model="form.url" type="password" autocomplete="off" :placeholder="editingId !== null ? 'Leave empty to keep the saved URL' : 'https://…'" />
        </div>
        <div v-if="fields.secret" class="grid gap-1.5">
          <Label for="ch-secret">{{ fields.secretLabel }}</Label>
          <Input id="ch-secret" v-model="form.secret" type="password" autocomplete="new-password" :placeholder="editingId !== null ? 'Leave empty to keep the saved key' : ''" />
        </div>
        <div class="flex items-center justify-between"><Label for="ch-on">Enabled</Label><Switch id="ch-on" v-model="form.enabled" /></div>
        <p v-if="problem" class="text-sm text-muted-foreground" role="status">{{ problem }}</p>
        <DialogFooter><Button type="submit" :disabled="saving || problem !== null">Save channel</Button></DialogFooter>
      </form>
    </DialogContent>
  </Dialog>

  <AlertDialog :open="ruleToDelete !== null" @update:open="(v) => !v && (ruleToDelete = null)">
    <AlertDialogContent>
      <AlertDialogHeader><AlertDialogTitle>Delete this rule?</AlertDialogTitle><AlertDialogDescription>Its alert, if firing, is cleared. A built-in rule comes back after a server restart.</AlertDialogDescription></AlertDialogHeader>
      <AlertDialogFooter><AlertDialogCancel>Keep it</AlertDialogCancel><AlertDialogAction @click="attempt('Could not delete the rule', () => store.deleteRule(ruleToDelete!), 'Rule deleted')">Delete</AlertDialogAction></AlertDialogFooter>
    </AlertDialogContent>
  </AlertDialog>

  <AlertDialog :open="channelToDelete !== null" @update:open="(v) => !v && (channelToDelete = null)">
    <AlertDialogContent>
      <AlertDialogHeader><AlertDialogTitle>Delete {{ channelToDelete?.name }}?</AlertDialogTitle><AlertDialogDescription>Alerts stop going there, and its saved URL and key are erased.</AlertDialogDescription></AlertDialogHeader>
      <AlertDialogFooter><AlertDialogCancel>Keep it</AlertDialogCancel><AlertDialogAction @click="attempt('Could not delete the channel', () => store.removeChannel(channelToDelete!.id), 'Channel deleted')">Delete</AlertDialogAction></AlertDialogFooter>
    </AlertDialogContent>
  </AlertDialog>
  </template>
  <template v-else>
    <PageHeader title="Alerts" description="Rules on the system metrics, and who hears about them." />
    <UnsupportedState feature="Alert rules" />
  </template>
</template>
