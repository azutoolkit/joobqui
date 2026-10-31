<script setup lang="ts">
import { consoleError } from '../utils/errors'
import { useEnvironment } from '../composables/useEnvironment'
import type { Observation } from '../types/console'
const scope = useEnvironment()
const name = ref(''), slug = ref(''), url = ref(''), error = ref('')
const pending = ref(false), saved = ref(false)
let controller: AbortController | undefined
let submission = 0
const report = ref<Observation | null>(null)
const allowed = computed(() => scope.identity.value?.role === 'admin' && !scope.identity.value?.environment_id)
function reset() { controller?.abort(); submission++; pending.value = false; name.value = ''; slug.value = ''; url.value = ''; error.value = ''; report.value = null; saved.value = false }
watch([scope.organization, scope.environment], reset)
watch([name, slug, url], () => { if (!pending.value && !saved.value) report.value = null })
onScopeDispose(() => { controller?.abort(); submission++; url.value = '' })
async function submit(save: boolean) {
  controller?.abort(); controller = new AbortController(); const attempt = ++submission
  pending.value = true; error.value = ''
  const version = scope.generation()
  try {
    const body = save ? { name: name.value, slug: slug.value, redis_url: url.value } : { redis_url: url.value }
    const result = await scope.api<{ report: Observation }>(save ? '/v1/environments' : '/v1/environments/probe', { method: 'POST', body: JSON.stringify(body), signal: controller.signal })
    if (scope.generation() !== version || attempt !== submission) return
    report.value = result.report
    if (save) { saved.value = true; url.value = ''; await scope.loadEnvironments() }
  } catch (e) { if (scope.generation() === version && attempt === submission && (e as Error).name !== 'AbortError') { error.value = consoleError(e); url.value = ''; report.value = null } }
  finally { if (attempt === submission) pending.value = false }
}
useHead({ title: 'Connect environment · JoobQUI' })
</script>
<template><div class="console-panel mb-6 p-6"><h2 class="text-lg font-semibold">Connect a private operations service</h2><p class="console-muted mt-2 text-sm">Full queue and workflow controls need an operations service beside your workers. Ask your deployment administrator to register and connect the environment. The Redis form below is for direct API connections.</p></div><ConnectionWizard v-model:name="name" v-model:slug="slug" v-model:url="url" :pending="pending" :error="error" :report="report" :saved="saved" :allowed="allowed" :demo="scope.demo.value" @probe="submit(false)" @save="submit(true)" @reset="reset" /></template>
