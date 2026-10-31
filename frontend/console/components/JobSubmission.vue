<script setup lang="ts">
const props = defineProps<{ busy: boolean; reset: string }>()
const emit = defineEmits<{ submit: [body: { job_type: string; queue: string; payload: unknown }, key: string] }>()
const type = ref(''), queue = ref(''), text = ref('{}'), error = ref(''), key = ref('')
watch(() => props.reset, () => { type.value = ''; queue.value = ''; text.value = '{}'; error.value = ''; key.value = '' })
watch([type, queue, text], () => { key.value = ''; error.value = '' })
function submit() {
  try { const payload: unknown = JSON.parse(text.value); if (!payload || Array.isArray(payload) || typeof payload !== 'object') throw new Error(); key.value ||= crypto.randomUUID(); emit('submit', { job_type: type.value, queue: queue.value, payload }, key.value) }
  catch { error.value = 'Enter a JSON object for the job payload.' }
}
</script>
<template><details class="mt-5 rounded-xl border border-base-300 bg-base-100"><summary class="cursor-pointer px-4 py-3 text-xs font-medium">Enqueue a registered job</summary><form class="grid gap-3 border-t border-base-300 p-4 sm:grid-cols-2" @submit.prevent="submit"><label class="text-xs console-muted">Published job type<input v-model="type" class="input input-sm mt-2 w-full font-mono" placeholder="MailJob" required maxlength="200" :disabled="busy" /></label><label class="text-xs console-muted">Registered queue<input v-model="queue" class="input input-sm mt-2 w-full font-mono" placeholder="mailers" required maxlength="100" :disabled="busy" /></label><label class="text-xs console-muted sm:col-span-2">JSON payload<textarea v-model="text" class="textarea mt-2 min-h-28 w-full font-mono text-xs" maxlength="60000" required :disabled="busy" /></label><p class="text-[11px] console-muted sm:col-span-2">The customer's published schema validates this payload. Retries of an unchanged submission reuse its idempotency key.</p><p v-if="error" class="text-xs text-error" role="alert">{{ error }}</p><button class="btn btn-primary btn-sm justify-self-start" :disabled="busy">{{ busy ? 'Submitting…' : 'Enqueue job' }}</button></form></details></template>
