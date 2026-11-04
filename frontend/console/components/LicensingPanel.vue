<script setup lang="ts">
import type { LicenseStatus, InstanceCredential } from '../composables/useLicensing'
const props = defineProps<{ data: LicenseStatus | null; credential: InstanceCredential | null; error: string; pending: boolean; notice: string; canAdmin: boolean; demo: boolean }>()
const emit = defineEmits<{ refresh: []; checkout: []; portal: []; register: [origin: string]; disable: [id: string]; copy: [] }>()
const origin = ref('')
const issuer = computed(() => typeof window !== 'undefined' ? window.location.origin : 'https://portal.joobqui.com')
const deploymentOrigin = computed(() => {
  if (!props.credential) return 'https://queues.internal.company.com'
  return props.credential.callback_uri.replace(/\/api\/v1\/saas\/callback$/, '')
})
const dockerSnippet = computed(() => {
  if (!props.credential) return ''
  return [
    'docker run -d --name joobqui \\',
    '  -p 8080:8080 \\',
    `  -e JOOBQUI_SAAS_ISSUER=${issuer.value} \\`,
    `  -e JOOBQUI_PUBLIC_ORIGIN=${deploymentOrigin.value} \\`,
    `  -e JOOBQUI_SAAS_ORGANIZATION_ID=${props.credential.organization_id} \\`,
    `  -e JOOBQUI_SAAS_CLIENT_ID=${props.credential.deployment_id} \\`,
    `  -e JOOBQUI_SAAS_CLIENT_SECRET=${props.credential.client_secret} \\`,
    '  -e JOOBQUI_SDK_TOKEN=$(openssl rand -hex 32) \\',
    '  -e SESSION_SECRET=$(openssl rand -hex 32) \\',
    '  -e REDIS_URL=redis://your-vpc-redis:6379/0 \\',
    '  ghcr.io/azutoolkit/joobqui-selfhosted:latest'
  ].join('\n')
})
async function copyDocker() {
  if (dockerSnippet.value && typeof navigator !== 'undefined' && navigator.clipboard) {
    await navigator.clipboard.writeText(dockerSnippet.value)
  }
}
</script>
<template><section class="space-y-5"><div><p class="text-[10px] uppercase tracking-wider text-primary">Workspace licensing</p><h1 class="mt-2 text-2xl font-semibold">Self-hosted licenses</h1><p class="console-muted mt-2 text-xs">Every user signs in through JoobQUI SaaS. A paid Stripe subscription authorizes operational access.</p></div><p v-if="demo" class="rounded-lg border border-warning/30 bg-warning/10 p-4 text-xs text-warning">Licensing is unavailable in demo mode. No payment or deployment is created.</p><p v-if="error" class="alert alert-error text-xs" role="alert">{{ error }}<button class="link" @click="emit('refresh')">Retry</button></p><p v-if="notice" role="status" class="rounded-lg border border-success/25 bg-success/10 p-3 text-xs text-success">{{ notice }}</p><div v-if="pending && !data" class="skeleton h-40 w-full" aria-label="Loading license" /><div v-else class="rounded-xl border border-base-300 bg-base-100 p-5"><span class="rounded-full px-2 py-1 text-xs" :class="data?.eligible ? 'bg-success/10 text-success' : 'bg-warning/10 text-warning'">{{ data?.eligible ? 'Paid license active' : 'Paid self-hosted license required' }}</span><div v-if="canAdmin" class="mt-5 flex flex-wrap gap-3"><button class="btn btn-primary btn-sm" :disabled="pending || data?.eligible" @click="emit('checkout')">Purchase license</button><button class="btn btn-sm" :disabled="pending" @click="emit('portal')">Manage Stripe subscription</button></div><p v-else class="console-muted mt-4 text-xs">Your organization administrator manages purchases and deployment credentials.</p></div><form v-if="canAdmin && data?.eligible" class="rounded-xl border border-base-300 bg-base-100 p-5" @submit.prevent="emit('register', origin)"><h2 class="text-sm font-semibold">Register a self-hosted deployment</h2><label class="fieldset mt-3"><span class="fieldset-legend">Deployment HTTPS origin</span><input v-model="origin" class="input w-full font-mono text-xs" type="url" placeholder="https://queues.example.com" required maxlength="500" /></label><p class="console-muted mt-2 text-xs">Use the exact origin. The callback path is fixed; deployment credentials stay on your server.</p><button class="btn btn-primary btn-sm mt-4" :disabled="pending">Register deployment</button></form><div v-if="credential" class="rounded-xl border border-warning/30 bg-base-100 p-5 space-y-4"><h2 class="text-sm font-semibold">Save your instance credential</h2><dl class="mt-3 space-y-3 font-mono text-xs"><div><dt class="console-muted">Organization ID</dt><dd class="mt-1 break-all">{{ credential.organization_id }}</dd></div><div><dt class="console-muted">Client / deployment ID</dt><dd class="mt-1 break-all">{{ credential.deployment_id }}</dd></div></dl><label class="fieldset mt-3"><span class="fieldset-legend">Private client secret · shown once</span><input class="input w-full font-mono text-xs" type="password" :value="credential.client_secret" readonly autocomplete="off" /></label><div class="flex flex-wrap gap-2"><button class="btn btn-sm" type="button" @click="emit('copy')">Copy private credential</button><button class="btn btn-outline btn-sm" type="button" @click="copyDocker">Copy docker run command</button></div><div class="rounded-lg border border-base-300 bg-base-200/60 p-3"><p class="text-[11px] font-medium">Single-container VPC deployment (Redis only, no PostgreSQL required)</p><pre class="mt-2 overflow-x-auto font-mono text-[11px] leading-relaxed">{{ dockerSnippet }}</pre></div></div><div class="overflow-auto rounded-xl border border-base-300 bg-base-100"><table class="table table-sm"><caption class="p-4 text-left text-sm font-semibold">Registered deployments</caption><thead><tr><th>Origin</th><th>Status</th><th><span class="sr-only">Actions</span></th></tr></thead><tbody><tr v-for="deployment in data?.deployments ?? []" :key="deployment.id"><td class="font-mono text-xs">{{ deployment.origin }}</td><td>{{ deployment.disabled ? 'Disabled' : 'Registered' }}</td><td class="flex items-center justify-end gap-2"><a v-if="!deployment.disabled" :href="`${deployment.origin.replace(/\/$/, '')}/ui/`" target="_blank" rel="noopener noreferrer" class="btn btn-outline btn-xs">Open console ↗</a><button v-if="canAdmin && !deployment.disabled" class="btn btn-ghost btn-xs text-error" :disabled="pending" @click="emit('disable', deployment.id)">Revoke deployment access</button></td></tr><tr v-if="!data?.deployments.length"><td colspan="3" class="h-24 text-center text-xs console-muted">No deployments registered.</td></tr></tbody></table></div></section></template>
