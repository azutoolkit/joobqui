<script setup lang="ts">
import type { EnrollmentToken, EnrollmentTokenInput, LicenseStatus, ProKey } from '../composables/useLicensing'
import { BILLING_INTERVALS, TIER_OPTIONS, parseBilling, planPrice, type BillingInterval, type SoldTier } from '../utils/plan'
import { QUICKSTART_URL, SELF_HOSTED_RUN } from '../../utils/links'
const props = withDefaults(defineProps<{ data: LicenseStatus | null; proKey?: ProKey | null; error: string; pending: boolean; redirecting?: 'checkout' | 'portal' | null; notice: string; canAdmin: boolean; demo: boolean; confirming?: boolean; preferredPlan?: string | null; preferredBilling?: string | null; salesUrl?: string; tokens?: EnrollmentToken[]; createdToken?: { token: string; enrollment_token: EnrollmentToken } | null }>(), { confirming: false, preferredPlan: null, salesUrl: 'mailto:sales@joobq.io', proKey: null, tokens: () => [], createdToken: null })
const emit = defineEmits<{ refresh: []; checkout: [choice: { tier: string; billing: string }]; portal: []; disable: [id: string]; mintProKey: []; copyProKey: []; createToken: [input: EnrollmentTokenInput]; revokeToken: [id: string]; copyToken: [] }>()
// Servers whose licence showed copy signals in the last day (more instances at once than the limit, several networks).
const flagged = computed(() => (props.data?.deployments ?? []).filter(d => !d.disabled && (d.anomaly_flags?.length ?? 0) > 0))
const signalText = (flag: string) => flag === 'instance_limit_exceeded' ? `more than ${props.data?.max_instances || 'the allowed number of'} instances at once` : flag === 'multiple_networks' ? 'check-ins from more than one network' : flag
const tokenForm = reactive({ name: '', allowed_origin: '', expires_in_hours: 24, max_uses: 1 })
function createToken() {
  emit('createToken', { name: tokenForm.name.trim(), allowed_origin: tokenForm.allowed_origin.trim() || null, expires_in_hours: Number(tokenForm.expires_in_hours) || 24, max_uses: Number(tokenForm.max_uses) || 1 })
}
const selectedTier = ref('pro')
const selectedBilling = ref<BillingInterval>('monthly')
const tierOptions = TIER_OPTIONS
// Only plans with a Stripe price can be bought here; the others (Enterprise by default) are sold by contact.
const plans = computed(() => props.data?.self_serve_plans ?? [])
const sold = computed(() => props.data?.self_serve_tiers ?? [])
const selfServe = (tier: string) => sold.value.includes(tier)
const intervalsFor = (tier: string) => BILLING_INTERVALS.filter(interval => plans.value.includes(`${tier}_${interval}`))
// What the card advertises is what is sold: only the billing periods that have a price.
const priceLine = (tier: string) => {
  const offered = (selfServe(tier) ? intervalsFor(tier) : BILLING_INTERVALS.filter(interval => planPrice(tier as SoldTier, interval))).map(interval => planPrice(tier as SoldTier, interval))
  return offered.join(' · ')
}
const intervalLabel = (interval: BillingInterval) => interval === 'yearly' ? 'Yearly' : 'Monthly'
const tierName = (tier: string) => tierOptions.find(option => option.id === tier)?.name ?? tier
// The website's choice preselects the plan once, when the sold plans first arrive; a later refresh keeps what the
// visitor picked since.
let preferenceApplied = false
watch([sold, plans], ([tiers]) => {
  if (!preferenceApplied && tiers.length) {
    preferenceApplied = true
    if (props.preferredPlan && tiers.includes(props.preferredPlan)) selectedTier.value = props.preferredPlan
    const wanted = parseBilling(props.preferredBilling)
    if (wanted && intervalsFor(selectedTier.value).includes(wanted)) selectedBilling.value = wanted
  }
  if (!tiers.includes(selectedTier.value) && tiers.length) selectedTier.value = tiers[0]!
  const intervals = intervalsFor(selectedTier.value)
  if (!intervals.includes(selectedBilling.value) && intervals.length) selectedBilling.value = intervals[0]!
}, { immediate: true })
watch(selectedTier, (tier) => {
  const intervals = intervalsFor(tier)
  if (!intervals.includes(selectedBilling.value) && intervals.length) selectedBilling.value = intervals[0]!
})
// The button that sent the browser to Stripe keeps a busy mark until the page is replaced.
const asked = ref<'purchase' | 'manage' | null>(null)
const leavingFrom = (button: 'purchase' | 'manage') => !!props.redirecting && asked.value === button
// An active subscription changes plan in the Stripe portal (Checkout would refuse a second subscription).
function purchase() {
  asked.value = 'purchase'
  if (props.data?.eligible && props.data.billing_portal) emit('portal')
  else emit('checkout', { tier: selectedTier.value, billing: selectedBilling.value })
}
function manage() {
  asked.value = 'manage'
  emit('portal')
}
const proKeyType = computed(() => props.data?.pro_key_type ?? 'none')
const proActive = computed(() => proKeyType.value !== 'none')
const proKeyTtl = computed(() => {
  const days = props.data?.pro_key_ttl_days
  return days ? `${days} days (set by the JoobQ team)` : 'platform default'
})
</script>
<template>
  <section class="space-y-5">
    <div>
      <p class="console-muted text-[10px] uppercase tracking-wider">Self-Hosted License & Deployments</p>
      <h1 class="mt-2 text-2xl font-semibold">Deployments & licensing</h1>
      <p class="console-muted mt-2 text-xs">Purchase or upgrade your license (one per server, unlimited accounts), and see the self-hosted servers connected to it.</p>
    </div>
    <p v-if="error" class="alert alert-error text-xs" role="alert">{{ error }}<button class="link" @click="emit('refresh')">Retry</button></p>
    <p v-if="notice" role="status" class="alert alert-success text-xs">{{ notice }}</p>
    <div v-if="flagged.length" role="alert" class="alert alert-warning text-xs" data-testid="anomaly-banner">
      <div>
        <p class="font-semibold">A licence of this organization is used more widely than expected.</p>
        <ul class="mt-1 list-disc pl-4">
          <li v-for="deployment in flagged" :key="deployment.id"><strong>{{ deployment.name || deployment.origin }}</strong>: {{ deployment.anomaly_flags!.map(signalText).join(', ') }} in the last hour.</li>
        </ul>
        <p class="mt-1">Replicas and blue/green deploys can explain it; a copy of the server's data volume can too. If it is not yours, disable the server below and connect it again.</p>
      </div>
    </div>
    <div v-if="pending && !data" class="skeleton h-40 w-full" aria-label="Loading license" />
    <div v-else class="rounded-lg border border-base-300 bg-base-100 p-5 space-y-4">
      <div class="flex flex-wrap items-center justify-between gap-3">
        <div class="flex flex-wrap items-center gap-2">
          <span class="rounded-md px-2.5 py-1 text-xs font-medium" :class="data?.eligible ? 'bg-success/10 text-success' : 'bg-warning/10 text-warning'">{{ data?.eligible ? 'Paid license active' : 'Paid self-hosted license required' }}</span>
          <span class="badge badge-outline badge-sm uppercase">{{ data?.tier ?? 'none' }} tier</span>
          <span class="badge badge-ghost badge-sm">{{ (data?.max_users ?? 0) === 0 ? 'Unlimited accounts' : `Up to ${data?.max_users} active users` }}</span>
          <span class="badge badge-ghost badge-sm">Up to {{ data?.max_deployments ?? 1 }} deployments</span>
          <span v-if="data?.sso_allowed" class="badge badge-outline badge-sm">SSO included</span>
        </div>
        <span v-if="data?.paid_until" class="console-muted font-mono text-xs">Valid until {{ new Date(data.paid_until).toLocaleDateString() }}</span>
      </div>
      <p v-if="confirming" role="status" class="flex items-center gap-2 text-xs"><span class="loading loading-spinner loading-xs" /> Confirming your payment with Stripe…</p>
      <p v-if="data?.manual_override" class="console-muted text-xs">This licence was granted by the JoobQ team. <a class="link" :href="salesUrl">Contact sales</a> to change it.</p>
      <template v-else-if="canAdmin">
        <fieldset class="grid gap-3 pt-2 sm:grid-cols-2">
          <legend class="sr-only">Plan</legend>
          <template v-for="tierOption in tierOptions" :key="tierOption.id">
            <label v-if="selfServe(tierOption.id)" class="cursor-pointer rounded-lg border p-3 transition-colors" :class="selectedTier === tierOption.id ? 'border-primary bg-primary/5' : 'border-base-300 hover:border-base-content/30'">
              <div class="flex items-center justify-between"><span class="text-xs font-semibold">{{ tierOption.name }}</span><input v-model="selectedTier" name="license-tier" type="radio" :value="tierOption.id" class="radio radio-primary radio-xs" :aria-label="`${tierOption.name} plan`" /></div>
              <p class="mt-1 text-[11px] font-medium">{{ priceLine(tierOption.id) }}</p>
              <p class="mt-0.5 text-[11px]">{{ tierOption.seats }}</p>
              <p class="console-muted mt-0.5 text-[10px]">{{ tierOption.sso }}</p>
            </label>
            <div v-else class="rounded-lg border border-base-300 p-3" :data-tier="tierOption.id">
              <span class="text-xs font-semibold">{{ tierOption.name }}</span>
              <p class="mt-1 text-[11px] font-medium">{{ priceLine(tierOption.id) }}</p>
              <p class="mt-0.5 text-[11px]">{{ tierOption.seats }}</p>
              <p class="console-muted mt-0.5 text-[10px]">{{ tierOption.sso }}</p>
              <a class="btn btn-outline btn-xs mt-2" :href="salesUrl">Contact sales</a>
            </div>
          </template>
        </fieldset>
        <fieldset v-if="intervalsFor(selectedTier).length > 1" class="flex flex-wrap gap-2 pt-1">
          <legend class="sr-only">Billing period</legend>
          <label v-for="interval in intervalsFor(selectedTier)" :key="interval" class="cursor-pointer rounded-lg border px-3 py-1.5 text-xs transition-colors" :class="selectedBilling === interval ? 'border-primary bg-primary/5' : 'border-base-300 hover:border-base-content/30'">
            <input v-model="selectedBilling" name="billing-period" type="radio" :value="interval" class="radio radio-primary radio-xs mr-2 align-middle" />{{ intervalLabel(interval) }} · {{ planPrice(selectedTier as SoldTier, interval) }}
          </label>
        </fieldset>
        <div class="flex flex-wrap gap-3 pt-1">
          <button v-if="sold.length" class="btn btn-primary btn-sm" :disabled="pending || confirming" :aria-busy="leavingFrom('purchase')" @click="purchase"><span v-if="leavingFrom('purchase')" class="loading loading-spinner loading-xs" aria-hidden="true" />{{ data?.eligible ? (data?.billing_portal ? `Upgrade or change plan` : `Switch to ${tierName(selectedTier)}`) : `Purchase ${tierName(selectedTier)} license` }}</button>
          <p v-else-if="data?.checkout_open === false" class="console-muted text-xs" data-testid="checkout-closed">Plans are not on sale yet. Start the 14-day trial below to run a server now.</p>
          <p v-else class="console-muted text-xs">Online purchase is not available here. <a class="link" :href="salesUrl">Contact sales</a>.</p>
          <button v-if="data?.billing_portal" class="btn btn-sm" :disabled="pending" :aria-busy="leavingFrom('manage')" @click="manage"><span v-if="leavingFrom('manage')" class="loading loading-spinner loading-xs" aria-hidden="true" />Manage Stripe billing & renewals</button>
        </div>
      </template>
    </div>
    <div v-if="data" class="rounded-lg border border-base-300 bg-base-100 p-5 space-y-3" data-testid="pro-key-card">
      <div class="flex flex-wrap items-center justify-between gap-2">
        <h2 class="text-sm font-semibold">Pro entitlement key</h2>
        <span class="badge badge-sm" :class="proActive ? 'badge-success' : 'badge-ghost'">{{ proActive ? 'Active' : 'Off' }}</span>
      </div>
      <p class="console-muted text-xs">Only servers and workers built before 0.9.0 use this key: from 0.9.0 JoobQ Pro is built into the server and needs no Pro key. Each connected deployment is still issued a signed Pro entitlement token (EdDSA / Ed25519) on every licence renewal. It is verified offline inside your deployment and never leaves it — the portal never stores it. A Pro key works only for the deployment and organization it was issued to; the server's workers get it from their server: those that joined with a join token (Settings → Workers on the server) in what they fetch, those that share its data volume through Redis.</p>
      <dl class="grid gap-3 text-xs sm:grid-cols-3">
        <div><dt class="console-muted">Type</dt><dd class="font-mono">{{ proKeyType }}</dd></div>
        <div><dt class="console-muted">Tier</dt><dd class="font-mono uppercase">{{ data.tier ?? 'none' }}</dd></div>
        <div><dt class="console-muted">Next-renewal expiry</dt><dd class="font-mono">{{ data.pro_key_expires_at ? new Date(data.pro_key_expires_at).toLocaleString() : '—' }}</dd></div>
      </dl>
      <p class="console-muted text-[11px]">Key lifetime: {{ proKeyTtl }}. Each connected server receives a fresh Pro key with its licence check-in.</p>
      <p v-if="data.trial_until" class="text-xs" data-testid="trial-running">Trial: one server is licensed until {{ new Date(data.trial_until).toLocaleString() }}. Buy a plan above before then to keep its console open.</p>
      <div v-if="canAdmin && !data.trial_used && !data.eligible" class="flex flex-wrap gap-2 pt-1">
        <button class="btn btn-outline btn-xs" type="button" :disabled="pending" @click="emit('mintProKey')">Start 14-day trial</button>
      </div>
      <p v-else-if="data.trial_used && !data.trial_until && !data.eligible" class="console-muted text-[11px]" data-testid="trial-used">This organization's 14-day trial was used.</p>
      <div v-if="proKey && !proKey.token" class="rounded-lg border border-success/30 bg-base-200/60 p-3" data-testid="trial-started">
        <p class="text-[11px] font-medium">Your trial runs until {{ new Date(proKey.expires_at).toLocaleString() }}. Connect one self-hosted server below: there is no key to copy.</p>
      </div>
      <div v-if="proKey?.token" class="rounded-lg border border-warning/30 bg-base-200/60 p-3 space-y-2" data-testid="pro-key-minted">
        <p class="text-[11px] font-medium">Your {{ proKey.type }} Pro key (`JOOBQ_PRO_LICENSE`) · shown once · expires {{ new Date(proKey.expires_at).toLocaleString() }}</p>
        <pre class="console-secret" data-testid="pro-key-value">{{ proKey.token }}</pre>
        <button class="btn btn-primary btn-xs" type="button" @click="emit('copyProKey')">Copy Pro key</button>
      </div>
    </div>
    <div v-if="data?.eligible" class="rounded-lg border border-base-300 bg-base-100 p-5" data-testid="connect-howto">
      <h2 class="text-sm font-semibold">Connect a self-hosted server</h2>
      <p class="console-muted mt-2 text-xs">Start the self-hosted image:</p>
      <pre class="mt-2 overflow-x-auto rounded-lg bg-base-200/60 p-3 font-mono text-[11px] select-all" tabindex="0" role="region" aria-label="Command that starts the self-hosted server" data-testid="connect-docker-command"><code>{{ SELF_HOSTED_RUN }}</code></pre>
      <p class="console-muted mt-2 text-xs">New to JoobQ? The <a class="link" :href="QUICKSTART_URL" target="_blank" rel="noopener noreferrer">quickstart guide</a> takes you from purchase to your first job.</p>
      <p class="console-muted mt-2 text-xs">Open it in a browser (or run <code>joobqui-selfhosted connect</code>): it shows a short code. Open <NuxtLink to="/connect" class="link">Connect a server</NuxtLink> here as an organization admin and approve the code. The server fetches its licence itself: there is no key to copy. Connecting again from a server at the same address reconnects it. Only approve a code your own server shows you.</p>
      <p v-if="data?.max_instances" class="console-muted mt-2 text-xs">Running more than {{ data.max_instances }} instances under one licence at the same time is flagged here and mailed to the admins, never refused.</p>
    </div>
    <div v-if="data?.eligible && canAdmin" class="rounded-lg border border-base-300 bg-base-100 p-5 space-y-3" data-testid="enrollment-tokens">
      <h2 class="text-sm font-semibold">Enrollment tokens</h2>
      <p class="console-muted text-xs">For unattended installs: a server started with <code>JOOBQUI_ENROLLMENT_TOKEN</code> connects itself, with no sign-in. A token is a secret: it works once by default, for 24 hours (at most 7 days, at most 10 uses), and can only connect servers to this organization. Every use is mailed to the admins.</p>
      <form class="grid gap-2 sm:grid-cols-5" @submit.prevent="createToken">
        <label class="sm:col-span-2 text-[11px]">Name<input v-model="tokenForm.name" class="input input-bordered input-sm mt-1 w-full" maxlength="100" placeholder="eu-west fleet" /></label>
        <label class="sm:col-span-3 text-[11px]">Only for this address (optional)<input v-model="tokenForm.allowed_origin" class="input input-bordered input-sm mt-1 w-full font-mono" placeholder="https://jobs.example.com" /></label>
        <label class="text-[11px]">Valid for (hours)<input v-model.number="tokenForm.expires_in_hours" type="number" min="1" max="168" class="input input-bordered input-sm mt-1 w-full" /></label>
        <label class="text-[11px]">Uses<input v-model.number="tokenForm.max_uses" type="number" min="1" max="10" class="input input-bordered input-sm mt-1 w-full" /></label>
        <div class="flex items-end sm:col-span-3"><button class="btn btn-primary btn-sm" type="submit" :disabled="pending">Create token</button></div>
      </form>
      <div v-if="createdToken" class="rounded-lg border border-warning/30 bg-base-200/60 p-3 space-y-2" data-testid="enrollment-token-created">
        <p class="text-[11px] font-medium">Your enrollment token · shown once · expires {{ new Date(createdToken.enrollment_token.expires_at).toLocaleString() }}</p>
        <pre class="console-secret" data-testid="enrollment-token-value">{{ createdToken.token }}</pre>
        <button class="btn btn-primary btn-xs" type="button" @click="emit('copyToken')">Copy token</button>
      </div>
      <ScrollRegion v-if="tokens.length" label="Enrollment tokens, scrolls sideways" class="overflow-x-auto">
        <table class="table table-sm">
          <thead><tr><th>Token</th><th>Address</th><th>Uses</th><th>Expires</th><th>Status</th><th><span class="sr-only">Actions</span></th></tr></thead>
          <tbody>
            <tr v-for="token in tokens" :key="token.id">
              <td><div class="text-xs font-medium">{{ token.name || '—' }}</div><div class="font-mono text-[11px] console-muted">{{ token.hint }}…</div></td>
              <td class="font-mono text-[11px]">{{ token.allowed_origin || 'any' }}</td>
              <td class="font-mono text-xs">{{ token.uses }} / {{ token.max_uses }}</td>
              <td class="font-mono text-[11px]">{{ new Date(token.expires_at).toLocaleString() }}</td>
              <td><span class="badge badge-xs" :class="token.active ? 'badge-success' : 'badge-ghost'">{{ token.revoked ? 'Revoked' : token.active ? 'Active' : token.uses >= token.max_uses ? 'Used' : 'Expired' }}</span></td>
              <td class="text-right"><button v-if="token.active" class="btn btn-ghost btn-xs text-error" :disabled="pending" @click="emit('revokeToken', token.id)">Revoke</button></td>
            </tr>
          </tbody>
        </table>
      </ScrollRegion>
    </div>
    <ScrollRegion label="Table, scrolls sideways" class="overflow-auto rounded-lg border border-base-300 bg-base-100">
      <table class="table table-sm">
        <caption class="p-4 text-left text-sm font-semibold">Connected self-hosted servers</caption>
        <thead><tr><th>Name / Origin</th><th>Status</th><th>Active Users</th><th>Version</th><th>Last Heartbeat</th><th><span class="sr-only">Actions</span></th></tr></thead>
        <tbody>
          <tr v-for="deployment in data?.deployments ?? []" :key="deployment.id">
            <td><div v-if="deployment.name" class="text-xs font-medium">{{ deployment.name }}</div><div class="font-mono text-xs console-muted">{{ deployment.origin }}</div></td>
            <td><span class="badge badge-xs" :class="deployment.disabled ? 'badge-error' : 'badge-success'">{{ deployment.disabled ? 'Disabled' : 'Active' }}</span><span v-if="!deployment.disabled && deployment.anomaly_flags?.length" class="badge badge-warning badge-xs ml-1">Flagged</span><span v-if="deployment.signed_checkins" class="badge badge-ghost badge-xs ml-1" title="Check-ins are signed with the server's own key">Signed</span></td>
            <td class="font-mono text-xs">{{ deployment.reported_users ?? 0 }} / {{ (data?.max_users ?? 5) === 0 ? '∞' : (data?.max_users ?? 5) }}</td>
            <td class="font-mono text-xs">{{ deployment.reported_version || '—' }}</td>
            <td class="font-mono text-xs">{{ deployment.last_heartbeat_at ? new Date(deployment.last_heartbeat_at).toLocaleString() : 'Awaiting heartbeat' }}</td>
            <td><div class="flex items-center justify-end gap-2">
              <a v-if="!deployment.disabled" :href="`${deployment.origin.replace(/\/$/, '')}/ui/`" target="_blank" rel="noopener noreferrer" class="btn btn-outline btn-xs">Open console ↗</a>
              <button v-if="canAdmin && !deployment.disabled" class="btn btn-ghost btn-xs text-error" :disabled="pending" @click="emit('disable', deployment.id)">Disable</button>
            </div></td>
          </tr>
          <tr v-if="!data?.deployments.length"><td colspan="6" class="h-24 text-center text-xs console-muted">No servers connected yet.</td></tr>
        </tbody>
      </table>
    </ScrollRegion>
  </section>
</template>
