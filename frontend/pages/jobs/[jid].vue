<script setup lang="ts">
import { ArrowLeft, RotateCcw, Trash2 } from 'lucide-vue-next'
import { toast } from 'vue-sonner'
import { ApiError } from '~/types/api'
import type { JobInfo, JobOutcome } from '~/types/job'
import { formatDateTime } from '~/utils/format'
import { describeOutcome } from '~/utils/job-outcome'

const route = useRoute()
const router = useRouter()
const jid = computed(() => String(route.params.jid))
useHead({ title: computed(() => `Job ${jid.value.slice(0, 8)} · JoobQ Console`) })
const { canOperate, operatorTitle } = useRole()

const job = ref<JobInfo | null>(null)
const problem = ref<string | null>(null)
const loading = ref(true)
const busy = ref(false)

async function load() {
  loading.value = true
  problem.value = null
  try {
    job.value = await useJoobqApi().jobs.get(jid.value)
  } catch (e) {
    job.value = null
    if (e instanceof ApiError && e.code === 'not_found') problem.value = e.message
    else problem.value = e instanceof Error ? e.message : 'Could not load the job'
  } finally {
    loading.value = false
  }
}
onMounted(load)
watch(jid, load)

const canRetry = computed(() => job.value !== null && ['delayed', 'retrying', 'dead'].includes(job.value.state))

async function act(verb: string, run: (j: JobInfo) => Promise<JobOutcome>, then: 'reload' | 'leave') {
  const current = job.value
  if (!current) return
  busy.value = true
  try {
    const { text, skipped, detail } = describeOutcome(verb, await run(current))
    skipped === 0 ? toast.success(text) : toast.warning(`${text}, ${skipped} skipped`, { description: detail })
    if (then === 'leave') await router.push(`/jobs?state=${current.state === 'dead' ? 'delayed' : current.state}`)
    else await load()
  } catch (e) {
    toastFailure(`Could not finish: ${verb}`, e)
  } finally {
    busy.value = false
  }
}

const target = (j: JobInfo) => ({ state: j.state, queue: j.queue })
const rows = computed(() => {
  const j = job.value
  if (!j) return []
  return [
    ['State', j.state], ['Queue', j.queue], ['Status', j.status ?? '—'],
    ['Retries', j.retries === null ? '—' : `${j.retries}${j.max_retries === null ? '' : ` / ${j.max_retries}`}`],
    ['Runs at', j.scheduled_at ? formatDateTime(j.scheduled_at) : '—'], ['Expires', j.expires ? formatDateTime(j.expires) : '—'], ['Stored size', `${j.size} bytes`],
  ] as const
})
</script>

<template>
  <PageHeader :title="`Job ${jid}`" description="Where the job is now, and what it carries.">
    <Button variant="outline" as-child><NuxtLink to="/jobs"><ArrowLeft /> All jobs</NuxtLink></Button>
    <Button :disabled="!job || !canRetry || busy || !canOperate" :title="operatorTitle" @click="act('retried', (j) => useJoobqApi().jobs.retry(target(j), [j.jid]), 'reload')"><RotateCcw /> {{ job?.state === 'dead' ? 'Re-drive' : 'Run now' }}</Button>
    <AlertDialog>
      <AlertDialogTrigger as-child><Button variant="outline" :disabled="!job || busy || !canOperate || job.state === 'processing'" :title="job?.state === 'processing' ? 'A worker is running this job' : operatorTitle"><Trash2 /> Delete</Button></AlertDialogTrigger>
      <AlertDialogContent>
        <AlertDialogHeader><AlertDialogTitle>Delete this job?</AlertDialogTitle><AlertDialogDescription>It is removed from Redis for good.</AlertDialogDescription></AlertDialogHeader>
        <AlertDialogFooter><AlertDialogCancel>Keep it</AlertDialogCancel><AlertDialogAction @click="act('deleted', (j) => useJoobqApi().jobs.delete(target(j), [j.jid]), 'leave')">Delete</AlertDialogAction></AlertDialogFooter>
      </AlertDialogContent>
    </AlertDialog>
  </PageHeader>

  <Skeleton v-if="loading" class="h-64" />
  <p v-else-if="problem" class="rounded-lg border border-danger/40 bg-danger/10 px-4 py-3 text-sm" role="alert">{{ problem }}</p>
  <template v-else-if="job">
    <Card>
      <CardContent class="pt-6">
        <dl class="grid gap-x-8 gap-y-3 sm:grid-cols-2 lg:grid-cols-3">
          <div v-for="[label, value] in rows" :key="label"><dt class="text-xs text-muted-foreground">{{ label }}</dt><dd class="font-mono text-sm">{{ value }}</dd></div>
        </dl>
      </CardContent>
    </Card>
    <p v-if="job.error" class="rounded-lg border border-danger/40 bg-danger/10 p-3 text-sm">{{ job.error }}</p>
    <p v-if="job.truncated" class="text-xs text-muted-foreground">This payload is {{ job.size }} bytes; large values are replaced by their size.</p>
    <JsonViewer :value="job.job" max-height="60vh" />
  </template>
</template>
