<script setup lang="ts">
import { Download, Lock, ScrollText } from 'lucide-vue-next'
import type { AuditEvent, AuditFilter, AuditOutcome } from '~/types/admin'
import { formatDateTime } from '~/utils/format'

useHead({ title: 'Audit · JoobQ Console' })
const { isAdmin } = useRole()
const { allows, requiredPlan } = useEntitlements()
const ns = useNamespaceFilter()
const api = () => useJoobqApi()

const form = reactive({ actor: '', action: '', outcome: 'all', from: '', to: '' })
const events = ref<AuditEvent[]>([])
const visibleEvents = computed(() => events.value.filter((e) => ns.matchesAuditEvent(e)))
const cursor = ref<string | null>(null)
const loading = ref(false)
const loaded = ref(false)
const failed = ref<string | null>(null)

const filter = (): AuditFilter => ({
  actor: form.actor,
  action: form.action,
  outcome: form.outcome === 'all' ? undefined : (form.outcome as AuditOutcome),
  from: form.from,
  to: form.to,
})

async function load(more = false) {
  loading.value = true
  failed.value = null
  try {
    const page = await api().admin.audit.list({ ...filter(), ...(more && cursor.value ? { cursor: cursor.value } : {}) })
    events.value = more ? [...events.value, ...page.items] : page.items
    cursor.value = page.next_cursor
  } catch (e) {
    failed.value = e instanceof Error ? e.message : 'Could not load the audit log.'
  } finally {
    loading.value = false
    loaded.value = true
  }
}
onMounted(() => isAdmin.value && load())
watch(isAdmin, (admin) => admin && !loaded.value && load())

const csvUrl = computed(() => (import.meta.client ? api().admin.audit.exportUrl(filter(), 'csv') : ''))
const jsonUrl = computed(() => (import.meta.client ? api().admin.audit.exportUrl(filter(), 'json') : ''))
const outcomeVariant = (o: AuditOutcome) => (o === 'success' ? 'success' : o === 'denied' ? 'warning' : 'danger')
</script>

<template>
  <PageHeader title="Audit" description="Every change made through the console and the API, and every sign-in.">
    <template v-if="isAdmin && allows('audit_export')">
      <Button as="a" variant="outline" :href="csvUrl" download><Download /> CSV</Button>
      <Button as="a" variant="outline" :href="jsonUrl" download><Download /> JSON</Button>
    </template>
    <Button v-else-if="isAdmin" variant="outline" disabled :title="`Audit export is included in the ${requiredPlan('audit_export')} plan`" data-testid="audit-export-locked"><Lock /> Export</Button>
  </PageHeader>

  <EmptyState v-if="!isAdmin" :icon="Lock" title="Admins only" description="The audit log needs the admin role." />
  <template v-else>
    <form class="flex flex-wrap items-end gap-3 rounded-xl border p-4" @submit.prevent="load()">
      <div class="space-y-1.5"><Label for="audit-actor">Actor</Label><Input id="audit-actor" v-model="form.actor" class="w-48" placeholder="ada@example.com" /></div>
      <div class="space-y-1.5"><Label for="audit-action">Action</Label><Input id="audit-action" v-model="form.action" class="w-48" placeholder="token.create" /></div>
      <div class="space-y-1.5">
        <Label for="audit-outcome">Outcome</Label>
        <Select v-model="form.outcome">
          <SelectTrigger id="audit-outcome" class="w-32"><SelectValue /></SelectTrigger>
          <SelectContent><SelectItem value="all">Any</SelectItem><SelectItem value="success">success</SelectItem><SelectItem value="failure">failure</SelectItem><SelectItem value="denied">denied</SelectItem></SelectContent>
        </Select>
      </div>
      <div class="space-y-1.5"><Label for="audit-from">From</Label><Input id="audit-from" v-model="form.from" type="date" class="w-40" /></div>
      <div class="space-y-1.5"><Label for="audit-to">To</Label><Input id="audit-to" v-model="form.to" type="date" class="w-40" /></div>
      <Button type="submit" :disabled="loading">Apply</Button>
    </form>

    <p v-if="failed" class="rounded-lg border border-danger/40 bg-danger/10 p-3 text-sm" role="alert">{{ failed }}</p>

    <Card class="py-0">
      <Table>
        <TableHeader>
          <TableRow class="hover:bg-transparent"><TableHead>Time</TableHead><TableHead>Actor</TableHead><TableHead>Action</TableHead><TableHead>Target</TableHead><TableHead>Outcome</TableHead><TableHead>From</TableHead></TableRow>
        </TableHeader>
        <TableBody>
          <template v-if="!loaded"><TableRow v-for="i in 5" :key="i"><TableCell v-for="j in 6" :key="j"><Skeleton class="h-5 w-full" /></TableCell></TableRow></template>
          <TableRow v-for="e in visibleEvents" v-else :key="e.id">
            <TableCell class="whitespace-nowrap text-muted-foreground">{{ formatDateTime(e.at) }}</TableCell>
            <TableCell><div>{{ e.actor }}</div><div v-if="e.role" class="text-xs text-muted-foreground">{{ e.role }}</div></TableCell>
            <TableCell class="font-mono text-xs">{{ e.action }}</TableCell>
            <TableCell class="max-w-xs truncate" :title="[e.target, e.detail].filter(Boolean).join(' · ')">{{ e.target }}<span v-if="e.detail" class="text-muted-foreground"> · {{ e.detail }}</span></TableCell>
            <TableCell><Badge :variant="outcomeVariant(e.outcome)">{{ e.outcome }}</Badge></TableCell>
            <TableCell class="font-mono text-xs text-muted-foreground" :title="`request ${e.request_id}`">{{ e.client }}</TableCell>
          </TableRow>
        </TableBody>
      </Table>
      <EmptyState v-if="loaded && visibleEvents.length === 0" class="m-4" :icon="ScrollText" :title="ns.isFiltered.value ? 'No audit events match the active filter' : 'No events'" :description="ns.isFiltered.value ? 'Clear the team or worker filter to see all audit events.' : 'Nothing matches. Changes and sign-ins are recorded here as they happen.'" />
    </Card>
    <div v-if="cursor" class="flex justify-center"><Button variant="outline" :disabled="loading" @click="load(true)">Load more</Button></div>
  </template>
</template>
