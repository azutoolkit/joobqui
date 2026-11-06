<script setup lang="ts">
import type { LicenseStatus, InstanceCredential, ProKey } from '../composables/useLicensing'
const props = withDefaults(defineProps<{ data: LicenseStatus | null; credential: InstanceCredential | null; proKey?: ProKey | null; error: string; pending: boolean; notice: string; canAdmin: boolean; demo: boolean; confirming?: boolean; preferredPlan?: string | null; salesUrl?: string }>(), { confirming: false, preferredPlan: null, salesUrl: 'mailto:sales@joobq.io', proKey: null })
const emit = defineEmits<{ refresh: []; checkout: [tier: string]; portal: []; register: [origin: string, name: string]; rotate: [id: string]; disable: [id: string]; copy: []; mintProKey: [type: string]; copyProKey: [] }>()
const origin = ref(''), deploymentName = ref(''), selectedTier = ref('starter')
const tierOptions = [
  { id: 'starter', name: 'Starter', seats: '5 active users · 1 deployment', sso: 'Local auth + 2FA' },
  { id: 'team', name: 'Team', seats: '25 active users · 3 deployments', sso: 'OIDC SSO included' },
  { id: 'enterprise', name: 'Enterprise', seats: 'Unlimited users · 10+ deployments', sso: 'OIDC SSO + priority support' },
]
// Only tiers with a Stripe price can be bought here; the others (Enterprise) are sold by contact.
const sold = computed(() => props.data?.self_serve_tiers ?? [])
const selfServe = (tier: string) => sold.value.includes(tier)
const tierName = (tier: string) => tierOptions.find(option => option.id === tier)?.name ?? tier
watch([sold, () => props.preferredPlan], ([tiers, preferred]) => {
  if (preferred && tiers.includes(preferred)) selectedTier.value = preferred
  else if (!tiers.includes(selectedTier.value) && tiers.length) selectedTier.value = tiers[0]!
}, { immediate: true })
// An active subscription changes plan in the Stripe portal (Checkout would refuse a second subscription).
function purchase() {
  if (props.data?.eligible && props.data.billing_portal) emit('portal')
  else emit('checkout', selectedTier.value)
}
const smartToken = computed(() => props.credential?.license_key || props.credential?.client_secret || '')
const proKeyType = computed(() => props.data?.pro_key_type ?? 'none')
const proActive = computed(() => proKeyType.value !== 'none')
const proKeyTtl = computed(() => {
  const days = props.data?.pro_key_ttl_days
  return days ? `${days} days (set by the JoobQ team)` : 'platform default'
})
const dockerfileSnippet = computed(() => {
  if (!smartToken.value) return ''
  return [
    'FROM ghcr.io/azutoolkit/joobqui-selfhosted:latest',
    'ARG JOOBQUI_LICENSE',
    'RUN mkdir -p /app/config && printf "%s" "$JOOBQUI_LICENSE" > /app/config/license.key',
  ].join('\n')
})
const dockerSnippet = computed(() => {
  if (!smartToken.value) return ''
  return [
    'docker run -d --name joobqui-selfhosted \\',
    '  -p 8080:8080 \\',
    `  -e JOOBQUI_LICENSE="${smartToken.value}" \\`,
    '  -e DATABASE_URL="postgres://postgres@your-db:5432/joobqui" \\',
    '  -e REDIS_URL="redis://your-vpc-redis:6379/0" \\',
    '  -e SESSION_SECRET="$(openssl rand -hex 32)" \\',
    '  ghcr.io/azutoolkit/joobqui-selfhosted:latest'
  ].join('\n')
})
async function copyDocker() {
  if (dockerSnippet.value && typeof navigator !== 'undefined' && navigator.clipboard) {
    await navigator.clipboard.writeText(dockerSnippet.value)
  }
}
async function copyDockerfile() {
  if (dockerfileSnippet.value && typeof navigator !== 'undefined' && navigator.clipboard) {
    await navigator.clipboard.writeText(dockerfileSnippet.value)
  }
}
</script>
<template>
  <section class="space-y-5">
    <div>
      <p class="text-[10px] uppercase tracking-wider text-primary">Self-Hosted License & Deployments</p>
      <h1 class="mt-2 text-2xl font-semibold">Deployments & licensing</h1>
      <p class="console-muted mt-2 text-xs">Purchase or upgrade your seat-based license, register self-hosted deployments, and embed or override your Smart License Key (`jq_lic_...`) for pain-free renewals.</p>
    </div>
    <p v-if="error" class="alert alert-error text-xs" role="alert">{{ error }}<button class="link" @click="emit('refresh')">Retry</button></p>
    <p v-if="notice" role="status" class="rounded-lg border border-success/25 bg-success/10 p-3 text-xs text-success">{{ notice }}</p>
    <div v-if="pending && !data" class="skeleton h-40 w-full" aria-label="Loading license" />
    <div v-else class="rounded-xl border border-base-300 bg-base-100 p-5 space-y-4">
      <div class="flex flex-wrap items-center justify-between gap-3">
        <div class="flex items-center gap-2">
          <span class="rounded-full px-2.5 py-1 text-xs font-medium" :class="data?.eligible ? 'bg-success/10 text-success' : 'bg-warning/10 text-warning'">{{ data?.eligible ? 'Paid license active' : 'Paid self-hosted license required' }}</span>
          <span class="badge badge-outline badge-sm uppercase">{{ data?.tier ?? 'starter' }} tier</span>
          <span class="badge badge-ghost badge-sm">{{ (data?.max_users ?? 5) === 0 ? 'Unlimited seats' : `Up to ${data?.max_users ?? 5} active users` }}</span>
          <span class="badge badge-ghost badge-sm">Up to {{ data?.max_deployments ?? 1 }} deployments</span>
          <span v-if="data?.sso_allowed" class="badge badge-primary badge-outline badge-sm">SSO included</span>
        </div>
        <span v-if="data?.paid_until" class="console-muted font-mono text-xs">Valid until {{ new Date(data.paid_until).toLocaleDateString() }}</span>
      </div>
      <p v-if="confirming" role="status" class="flex items-center gap-2 text-xs"><span class="loading loading-spinner loading-xs" /> Confirming your payment with Stripe…</p>
      <p v-if="data?.manual_override" class="console-muted text-xs">This licence was granted by the JoobQ team. <a class="link" :href="salesUrl">Contact sales</a> to change it.</p>
      <template v-else-if="canAdmin">
        <div class="grid gap-3 pt-2 sm:grid-cols-3">
          <template v-for="tierOption in tierOptions" :key="tierOption.id">
            <label v-if="selfServe(tierOption.id)" class="cursor-pointer rounded-lg border p-3 transition-colors" :class="selectedTier === tierOption.id ? 'border-primary bg-primary/5' : 'border-base-300 hover:border-base-content/30'">
              <div class="flex items-center justify-between"><span class="text-xs font-semibold">{{ tierOption.name }}</span><input v-model="selectedTier" type="radio" :value="tierOption.id" class="radio radio-primary radio-xs" :aria-label="`${tierOption.name} plan`" /></div>
              <p class="mt-1 text-[11px] font-medium">{{ tierOption.seats }}</p>
              <p class="console-muted mt-0.5 text-[10px]">{{ tierOption.sso }}</p>
            </label>
            <div v-else class="rounded-lg border border-base-300 p-3" :data-tier="tierOption.id">
              <span class="text-xs font-semibold">{{ tierOption.name }}</span>
              <p class="mt-1 text-[11px] font-medium">{{ tierOption.seats }}</p>
              <p class="console-muted mt-0.5 text-[10px]">{{ tierOption.sso }}</p>
              <a class="btn btn-outline btn-xs mt-2" :href="salesUrl">Contact sales</a>
            </div>
          </template>
        </div>
        <div class="flex flex-wrap gap-3 pt-1">
          <button v-if="sold.length" class="btn btn-primary btn-sm" :disabled="pending || confirming" @click="purchase">{{ data?.eligible ? (data?.billing_portal ? `Upgrade or change plan` : `Switch to ${tierName(selectedTier)}`) : `Purchase ${tierName(selectedTier)} license` }}</button>
          <p v-else class="console-muted text-xs">Online purchase is not available here. <a class="link" :href="salesUrl">Contact sales</a>.</p>
          <button v-if="data?.billing_portal" class="btn btn-sm" :disabled="pending" @click="emit('portal')">Manage Stripe billing & renewals</button>
        </div>
      </template>
    </div>
    <div v-if="data" class="rounded-xl border border-base-300 bg-base-100 p-5 space-y-3" data-testid="pro-key-card">
      <div class="flex flex-wrap items-center justify-between gap-2">
        <h2 class="text-sm font-semibold">Pro entitlement key</h2>
        <span class="badge badge-sm" :class="proActive ? 'badge-success' : 'badge-ghost'">{{ proActive ? 'Active' : 'Off' }}</span>
      </div>
      <p class="console-muted text-xs">Each connected deployment is issued a signed Pro entitlement token (EdDSA / Ed25519) on every licence renewal. It is verified offline inside your deployment and never leaves it — the portal never stores it.</p>
      <dl class="grid gap-3 text-xs sm:grid-cols-3">
        <div><dt class="console-muted">Type</dt><dd class="font-mono">{{ proKeyType }}</dd></div>
        <div><dt class="console-muted">Tier</dt><dd class="font-mono uppercase">{{ data.tier ?? 'starter' }}</dd></div>
        <div><dt class="console-muted">Next-renewal expiry</dt><dd class="font-mono">{{ data.pro_key_expires_at ? new Date(data.pro_key_expires_at).toLocaleString() : '—' }}</dd></div>
      </dl>
      <p class="console-muted text-[11px]">Key lifetime: {{ proKeyTtl }}. Use “Rotate key” on a deployment below to force a fresh Pro token on its next renewal.</p>
      <div v-if="canAdmin" class="flex flex-wrap gap-2 pt-1">
        <button class="btn btn-outline btn-xs" type="button" :disabled="pending" @click="emit('mintProKey', 'trial')">Start 14-day trial</button>
        <button class="btn btn-ghost btn-xs" type="button" :disabled="pending" @click="emit('mintProKey', 'developer')">Get developer key</button>
      </div>
      <div v-if="proKey" class="rounded-lg border border-warning/30 bg-base-200/60 p-3 space-y-2" data-testid="pro-key-minted">
        <p class="text-[11px] font-medium">Your {{ proKey.type }} Pro key (`JOOBQ_PRO_LICENSE`) · shown once · expires {{ new Date(proKey.expires_at).toLocaleString() }}</p>
        <input class="input input-sm w-full font-mono text-[11px]" type="text" :value="proKey.token" readonly autocomplete="off" />
        <button class="btn btn-primary btn-xs" type="button" @click="emit('copyProKey')">Copy Pro key</button>
      </div>
    </div>
    <form v-if="canAdmin && data?.eligible" class="rounded-xl border border-base-300 bg-base-100 p-5" @submit.prevent="emit('register', origin, deploymentName)">
      <h2 class="text-sm font-semibold">Register a self-hosted deployment</h2>
      <div class="mt-3 grid gap-3 sm:grid-cols-2">
        <label class="fieldset"><span class="fieldset-legend">Deployment label</span><input v-model="deploymentName" class="input w-full text-xs" type="text" placeholder="Production VPC" maxlength="120" /></label>
        <label class="fieldset"><span class="fieldset-legend">Deployment HTTPS origin</span><input v-model="origin" class="input w-full font-mono text-xs" type="url" placeholder="https://queues.example.com" required maxlength="500" /></label>
      </div>
      <p class="console-muted mt-2 text-xs">Returns a self-contained Smart License Key (`jq_lic_...`) that you can bake into your custom Docker image or pass via `JOOBQUI_LICENSE`.</p>
      <button class="btn btn-primary btn-sm mt-4" :disabled="pending">Register deployment & mint Smart License Key</button>
    </form>
    <div v-if="credential" class="rounded-xl border border-warning/30 bg-base-100 p-5 space-y-4">
      <h2 class="text-sm font-semibold">Your Smart License Key (`jq_lic_...`) · shown once</h2>
      <label class="fieldset"><span class="fieldset-legend">Self-contained Smart License Key (embed in `/app/config/license.key` or `JOOBQUI_LICENSE`)</span><input class="input w-full font-mono text-xs" type="text" :value="smartToken" readonly autocomplete="off" /></label>
      <div class="flex flex-wrap gap-2">
        <button class="btn btn-primary btn-sm" type="button" @click="emit('copy')">Copy Smart License Key</button>
        <button class="btn btn-outline btn-sm" type="button" @click="copyDockerfile">Copy custom Dockerfile snippet</button>
        <button class="btn btn-outline btn-sm" type="button" @click="copyDocker">Copy docker run override command</button>
      </div>
      <div class="grid gap-3 md:grid-cols-2">
        <div class="rounded-lg border border-base-300 bg-base-200/60 p-3">
          <p class="text-[11px] font-medium">Option 1: Bake into custom self-hosted Docker image</p>
          <pre class="mt-2 overflow-x-auto font-mono text-[11px] leading-relaxed">{{ dockerfileSnippet }}</pre>
        </div>
        <div class="rounded-lg border border-base-300 bg-base-200/60 p-3">
          <p class="text-[11px] font-medium">Option 2: Runtime `JOOBQUI_LICENSE` env override (zero-rebuild renewal)</p>
          <pre class="mt-2 overflow-x-auto font-mono text-[11px] leading-relaxed">{{ dockerSnippet }}</pre>
        </div>
      </div>
    </div>
    <div class="overflow-auto rounded-xl border border-base-300 bg-base-100">
      <table class="table table-sm">
        <caption class="p-4 text-left text-sm font-semibold">Registered self-hosted deployments</caption>
        <thead><tr><th>Name / Origin</th><th>Status</th><th>Active Users</th><th>Version</th><th>Last Heartbeat</th><th><span class="sr-only">Actions</span></th></tr></thead>
        <tbody>
          <tr v-for="deployment in data?.deployments ?? []" :key="deployment.id">
            <td><div v-if="deployment.name" class="text-xs font-medium">{{ deployment.name }}</div><div class="font-mono text-xs console-muted">{{ deployment.origin }}</div></td>
            <td><span class="badge badge-xs" :class="deployment.disabled ? 'badge-error' : 'badge-success'">{{ deployment.disabled ? 'Disabled' : 'Active' }}</span></td>
            <td class="font-mono text-xs">{{ deployment.reported_users ?? 0 }} / {{ (data?.max_users ?? 5) === 0 ? '∞' : (data?.max_users ?? 5) }}</td>
            <td class="font-mono text-xs">{{ deployment.reported_version || '—' }}</td>
            <td class="font-mono text-xs">{{ deployment.last_heartbeat_at ? new Date(deployment.last_heartbeat_at).toLocaleString() : 'Awaiting heartbeat' }}</td>
            <td class="flex items-center justify-end gap-2">
              <a v-if="!deployment.disabled" :href="`${deployment.origin.replace(/\/$/, '')}/ui/`" target="_blank" rel="noopener noreferrer" class="btn btn-outline btn-xs">Open console ↗</a>
              <button v-if="canAdmin && !deployment.disabled" class="btn btn-ghost btn-xs" :disabled="pending" @click="emit('rotate', deployment.id)">Rotate key</button>
              <button v-if="canAdmin && !deployment.disabled" class="btn btn-ghost btn-xs text-error" :disabled="pending" @click="emit('disable', deployment.id)">Disable</button>
            </td>
          </tr>
          <tr v-if="!data?.deployments.length"><td colspan="6" class="h-24 text-center text-xs console-muted">No deployments registered yet.</td></tr>
        </tbody>
      </table>
    </div>
  </section>
</template>
