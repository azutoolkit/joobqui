<script setup lang="ts">
import { Copy, Cpu, ExternalLink, Terminal } from 'lucide-vue-next'
import { toast } from 'vue-sonner'

useHead({ title: 'Workers · JoobQ Console' })
const store = useWorkerStore()
const { supports } = useCapabilities()
const now = useClock()
onMounted(() => store.load())

const selectedSdk = ref<'crystal' | 'python' | 'typescript' | 'go'>('python')
const sdkSnippets: Record<'crystal' | 'python' | 'typescript' | 'go', string> = {
  crystal: 'REDIS_URL=redis://localhost:6379/0 ./bin/joobqui-worker --worker',
  python: `from joobq_sdk import JoobQClient, JoobQWorker
client = JoobQClient("http://127.0.0.1:8080", "dev-sdk-token-12345")
worker = JoobQWorker(client, app={}, worker_id="py-worker-1", queues=["default"])
worker.start()`,
  typescript: `import { JoobQClient, JoobQWorker } from './sdks/typescript'
const client = new JoobQClient({ baseUrl: 'http://127.0.0.1:8080', token: 'dev-sdk-token-12345' })
const worker = new JoobQWorker(client, {}, 'ts-worker-1', ['default'])
await worker.start()`,
  go: `client := joobqsdk.NewClient("http://127.0.0.1:8080", "dev-sdk-token-12345")
worker := joobqsdk.NewWorker(client, app, "go-worker-1", []string{"default"})
worker.Start(ctx, time.Second)`,
}
async function copySnippet() {
  try {
    await navigator.clipboard.writeText(sdkSnippets[selectedSdk.value])
    toast.success('Copied worker snippet')
  } catch {
    toast.error('Could not copy snippet')
  }
}
</script>

<template>
  <PageHeader title="Workers" :description="`${store.healthy.length} of ${store.list.length} nodes reporting`">
    <Button as="a" variant="outline" size="sm" href="/api/v1/sdk/openapi.json" target="_blank" rel="noopener noreferrer">
      <ExternalLink class="size-3.5" /> SDK OpenAPI 3.1
    </Button>
  </PageHeader>
  <UnsupportedState v-if="!supports('worker_registry')" feature="the worker registry (joobq 0.4.2+)" />
  <template v-else>
    <p v-if="store.error" class="rounded-lg border border-danger/40 bg-danger/10 px-4 py-3 text-sm text-danger" role="alert">{{ store.error }}</p>
    <div v-if="!store.loaded" class="grid gap-4 md:grid-cols-2 xl:grid-cols-3"><Skeleton v-for="i in 3" :key="i" class="h-60" /></div>
    <EmptyState v-else-if="store.list.length === 0" :icon="Cpu" title="No workers connected" description="Start a Crystal worker or connect a Polyglot SDK worker over /api/v1/sdk; it registers itself and shows up here within seconds." />
    <div v-else class="grid gap-4 md:grid-cols-2 xl:grid-cols-3">
      <WorkerCard v-for="w in store.list" :key="w.id" :worker="w" :stale="store.isStale(w)" :now="now" />
    </div>

    <Card class="mt-4">
      <CardHeader class="flex-row flex-wrap items-center justify-between gap-2 space-y-0">
        <div>
          <CardTitle class="flex items-center gap-2 text-sm"><Terminal class="size-4" /> Polyglot SDK Gateway · <code class="font-mono text-xs">/api/v1/sdk</code></CardTitle>
          <CardDescription class="mt-1 text-xs">Connect workers in Go, Python, TypeScript, Ruby, Java, Rust, PHP, .NET, or Crystal using <code class="font-mono">Bearer JOOBQUI_SDK_TOKEN</code>.</CardDescription>
        </div>
        <div class="flex items-center gap-1.5">
          <Button v-for="lang in (['python', 'typescript', 'go', 'crystal'] as const)" :key="lang" size="sm" :variant="selectedSdk === lang ? 'default' : 'outline'" class="h-7 px-2.5 font-mono text-xs uppercase" @click="selectedSdk = lang">{{ lang }}</Button>
          <Button size="sm" variant="ghost" class="h-7 px-2.5 text-xs" @click="copySnippet"><Copy class="size-3.5" /> Copy</Button>
        </div>
      </CardHeader>
      <CardContent>
        <pre class="overflow-x-auto rounded-lg border bg-muted/40 p-3 font-mono text-xs leading-relaxed">{{ sdkSnippets[selectedSdk] }}</pre>
      </CardContent>
    </Card>
  </template>
</template>
