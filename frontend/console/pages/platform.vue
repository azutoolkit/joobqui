<script setup lang="ts">
import { useEnvironment } from '../composables/useEnvironment'
import { consoleError } from '../utils/errors'

interface PlatformOrganization {
  id: string
  slug: string
  name: string
  tier: string
  status: string
  max_users: number
  max_deployments: number
  sso_allowed: boolean
  manual_override: boolean
  paid_until?: string | null
  active_deployments: number
  pro_key_ttl_days?: number | null
}

interface PlatformDeployment {
  id: string
  organization_id: string
  organization_name: string
  name: string
  origin: string
  disabled: boolean
  last_heartbeat_at?: string | null
  reported_users: number
  reported_version?: string | null
  pro_revoked: boolean
}

interface ProUsageReport {
  organization_id: string
  organization: string
  deployment_id: string
  deployment_name: string
  instance_id: string
  worker_count: number
  features: string[]
  pro_active: boolean
  reported_at: string
  servers: number
  instance_count: number
  flags: string[]
}

const scope = useEnvironment()
const organizations = ref<PlatformOrganization[]>([])
const deployments = ref<PlatformDeployment[]>([])
const proUsage = ref<ProUsageReport[]>([])
const ttlDrafts = reactive<Record<string, string>>({})
const loading = ref(false)
const error = ref('')
const notice = ref('')
const selectedOrg = ref('')
const overrideTier = ref('enterprise')
const overrideSeats = ref(0)
const overrideDeployments = ref(10)
const overrideSso = ref(true)

async function load() {
  loading.value = true
  error.value = ''
  try {
    const [orgs, deps, usage] = await Promise.all([
      scope.api<PlatformOrganization[]>('/v1/platform/organizations'),
      scope.api<PlatformDeployment[]>('/v1/platform/deployments'),
      scope.api<ProUsageReport[]>('/v1/platform/pro-usage'),
    ])
    organizations.value = orgs
    deployments.value = deps
    proUsage.value = usage
    for (const org of orgs) ttlDrafts[org.id] = org.pro_key_ttl_days == null ? '' : String(org.pro_key_ttl_days)
  } catch (e) {
    error.value = consoleError(e)
  } finally {
    loading.value = false
  }
}

async function grantLicense() {
  if (!selectedOrg.value) return
  loading.value = true
  error.value = ''
  notice.value = ''
  try {
    await scope.api(`/v1/platform/organizations/${encodeURIComponent(selectedOrg.value)}/license`, {
      method: 'PATCH',
      body: JSON.stringify({
        tier: overrideTier.value,
        status: 'active',
        max_users: Number(overrideSeats.value),
        max_deployments: Number(overrideDeployments.value),
        sso_allowed: overrideSso.value,
        manual_override: true,
      }),
    })
    notice.value = 'Organization license override applied.'
    await load()
  } catch (e) {
    error.value = consoleError(e)
  } finally {
    loading.value = false
  }
}

async function saveProKeyTtl(org: PlatformOrganization) {
  loading.value = true
  error.value = ''
  notice.value = ''
  try {
    const raw = (ttlDrafts[org.id] ?? '').trim()
    const body = raw === '' ? { pro_key_ttl_days: null } : { pro_key_ttl_days: Number(raw) }
    await scope.api(`/v1/platform/organizations/${encodeURIComponent(org.id)}/pro-key-ttl`, { method: 'PATCH', body: JSON.stringify(body) })
    notice.value = `Pro key lifetime updated for ${org.name}. Only newly issued keys use it.`
    await load()
  } catch (e) {
    error.value = consoleError(e)
  } finally {
    loading.value = false
  }
}

async function toggleProRevoke(dep: PlatformDeployment) {
  loading.value = true
  error.value = ''
  notice.value = ''
  try {
    const action = dep.pro_revoked ? 'restore' : 'revoke'
    await scope.api(`/v1/platform/deployments/${encodeURIComponent(dep.id)}/pro/${action}`, { method: 'POST', body: '{}' })
    notice.value = `Pro entitlement ${action === 'revoke' ? 'revoked' : 'restored'} for ${dep.origin}; it takes effect at the next renewal, on servers and workers built before 0.9.0 only.`
    await load()
  } catch (e) {
    error.value = consoleError(e)
  } finally {
    loading.value = false
  }
}

async function toggleDeployment(dep: PlatformDeployment) {
  loading.value = true
  error.value = ''
  notice.value = ''
  try {
    const action = dep.disabled ? 'enable' : 'disable'
    await scope.api(`/v1/platform/deployments/${encodeURIComponent(dep.id)}/${action}`, {
      method: 'POST',
      body: '{}',
    })
    notice.value = `Deployment ${dep.origin} ${action}d.`
    await load()
  } catch (e) {
    error.value = consoleError(e)
  } finally {
    loading.value = false
  }
}

onMounted(load)
useHead({ title: 'Platform creator · JoobQUI' })
</script>
<template>
  <section class="space-y-6">
    <div>
      <p class="console-muted text-[10px] uppercase tracking-wider">Platform Creator Administration</p>
      <h1 class="mt-2 text-2xl font-semibold">Global organizations & connected deployments</h1>
      <p class="console-muted mt-1 text-xs">View and override customer license tiers, seat allocations, and connected self-hosted deployments across the platform.</p>
    </div>

    <p v-if="error" class="alert alert-error text-xs" role="alert">{{ error }}</p>
    <p v-if="notice" class="alert alert-success text-xs" role="status">{{ notice }}</p>

    <form class="rounded-lg border border-base-300 bg-base-100 p-5 space-y-4" @submit.prevent="grantLicense">
      <h2 class="text-sm font-semibold">Grant or override customer organization license</h2>
      <div class="grid gap-3 sm:grid-cols-2 lg:grid-cols-5">
        <label class="fieldset">
          <span class="fieldset-legend">Customer organization</span>
          <select v-model="selectedOrg" class="select select-sm w-full text-xs" required>
            <option value="" disabled>Select organization…</option>
            <option v-for="org in organizations" :key="org.id" :value="org.id">{{ org.name }} ({{ org.tier }})</option>
          </select>
        </label>
        <label class="fieldset">
          <span class="fieldset-legend">Tier</span>
          <select v-model="overrideTier" class="select select-sm w-full text-xs">
            <option value="pro">Pro</option>
            <option value="enterprise">Enterprise</option>
          </select>
        </label>
        <label class="fieldset">
          <span class="fieldset-legend">Max users (0 = unlimited)</span>
          <input v-model.number="overrideSeats" type="number" min="0" class="input input-sm w-full font-mono text-xs" />
        </label>
        <label class="fieldset">
          <span class="fieldset-legend">Max deployments</span>
          <input v-model.number="overrideDeployments" type="number" min="1" class="input input-sm w-full font-mono text-xs" />
        </label>
        <label class="fieldset flex items-center gap-2 pt-6">
          <input v-model="overrideSso" type="checkbox" class="checkbox checkbox-primary checkbox-xs" />
          <span class="text-xs">Allow OIDC SSO</span>
        </label>
      </div>
      <button class="btn btn-primary btn-sm" :disabled="loading || !selectedOrg">Apply license override</button>
    </form>

    <ScrollRegion label="Table, scrolls sideways" class="overflow-auto rounded-lg border border-base-300 bg-base-100">
      <table class="table table-sm">
        <caption class="p-4 text-left text-sm font-semibold">Customer organizations</caption>
        <thead><tr><th>Organization</th><th>Status</th><th>Tier</th><th>Max Users</th><th>Deployments</th><th>SSO</th><th>Override</th><th>Pro key TTL (days)</th></tr></thead>
        <tbody>
          <tr v-for="org in organizations" :key="org.id">
            <td><div class="text-xs font-medium">{{ org.name }}</div><div class="font-mono text-[10px] console-muted">{{ org.id }}</div></td>
            <td><span class="badge badge-xs" :class="org.status === 'active' ? 'badge-success' : 'badge-warning'">{{ org.status }}</span></td>
            <td class="uppercase font-mono text-xs">{{ org.tier }}</td>
            <td class="font-mono text-xs">{{ org.max_users === 0 ? '∞' : org.max_users }}</td>
            <td class="font-mono text-xs">{{ org.active_deployments }} / {{ org.max_deployments }}</td>
            <td>{{ org.sso_allowed ? 'Yes' : 'No' }}</td>
            <td>{{ org.manual_override ? 'Locked' : 'Stripe' }}</td>
            <td>
              <div class="flex items-center gap-1">
                <input v-model="ttlDrafts[org.id]" type="number" min="1" max="3650" placeholder="default" class="input input-xs w-20 font-mono text-xs" :aria-label="`Pro key TTL for ${org.name}`" />
                <button class="btn btn-ghost btn-xs" :disabled="loading" @click="saveProKeyTtl(org)">Save</button>
              </div>
            </td>
          </tr>
          <tr v-if="!organizations.length"><td colspan="8" class="h-20 text-center text-xs console-muted">No customer organizations found.</td></tr>
        </tbody>
      </table>
    </ScrollRegion>

    <ScrollRegion label="Table, scrolls sideways" class="overflow-auto rounded-lg border border-base-300 bg-base-100">
      <table class="table table-sm">
        <caption class="p-4 text-left text-sm font-semibold">All connected self-hosted deployments <span class="console-muted font-normal">(Pro keys are used only by servers and workers built before 0.9.0; later ones need none)</span></caption>
        <thead><tr><th>Organization</th><th>Deployment</th><th>Status</th><th>Pro</th><th>Reported Users</th><th>Version</th><th>Last Heartbeat</th><th><span class="sr-only">Action</span></th></tr></thead>
        <tbody>
          <tr v-for="dep in deployments" :key="dep.id">
            <td class="text-xs font-medium">{{ dep.organization_name }}</td>
            <td><div v-if="dep.name" class="text-xs font-medium">{{ dep.name }}</div><div class="font-mono text-xs console-muted">{{ dep.origin }}</div></td>
            <td><span class="badge badge-xs" :class="dep.disabled ? 'badge-error' : 'badge-success'">{{ dep.disabled ? 'Disabled' : 'Active' }}</span></td>
            <td><span class="badge badge-xs" :class="dep.pro_revoked ? 'badge-error' : 'badge-ghost'">{{ dep.pro_revoked ? 'Revoked' : 'Enabled' }}</span></td>
            <td class="font-mono text-xs">{{ dep.reported_users }}</td>
            <td class="font-mono text-xs">{{ dep.reported_version || '—' }}</td>
            <td class="font-mono text-xs">{{ dep.last_heartbeat_at ? new Date(dep.last_heartbeat_at).toLocaleString() : 'Never' }}</td>
            <td class="text-right">
              <div class="flex items-center justify-end gap-1">
                <button class="btn btn-ghost btn-xs" :class="dep.pro_revoked ? 'text-success' : 'text-warning'" :disabled="loading" @click="toggleProRevoke(dep)">{{ dep.pro_revoked ? 'Restore Pro' : 'Revoke Pro' }}</button>
                <button class="btn btn-xs" :class="dep.disabled ? 'btn-outline btn-success' : 'btn-ghost text-error'" :disabled="loading" @click="toggleDeployment(dep)">{{ dep.disabled ? 'Enable' : 'Disable' }}</button>
              </div>
            </td>
          </tr>
          <tr v-if="!deployments.length"><td colspan="8" class="h-20 text-center text-xs console-muted">No connected deployments across the platform.</td></tr>
        </tbody>
      </table>
    </ScrollRegion>

    <ScrollRegion label="Table, scrolls sideways" class="overflow-auto rounded-lg border border-base-300 bg-base-100">
      <table class="table table-sm">
        <caption class="p-4 text-left text-sm font-semibold">Pro usage &amp; anomalies <span class="console-muted font-normal">(advisory — never auto-blocking)</span></caption>
        <thead><tr><th>Organization</th><th>Instance</th><th>Instances / Servers</th><th>Workers</th><th>Pro features</th><th>Pro</th><th>Reported</th><th>Flags</th></tr></thead>
        <tbody>
          <tr v-for="report in proUsage" :key="report.deployment_id + ':' + report.instance_id">
            <td class="text-xs font-medium">{{ report.organization }}</td>
            <td><div v-if="report.deployment_name" class="text-xs">{{ report.deployment_name }}</div><div class="font-mono text-[10px] console-muted">{{ report.instance_id }}</div></td>
            <td class="font-mono text-xs">{{ report.instance_count }} / {{ report.servers === 0 ? '∞' : report.servers }}</td>
            <td class="font-mono text-xs">{{ report.worker_count }}</td>
            <td class="font-mono text-[10px]">{{ report.features.length ? report.features.join(', ') : '—' }}</td>
            <td><span class="badge badge-xs" :class="report.pro_active ? 'badge-success' : 'badge-ghost'">{{ report.pro_active ? 'On' : 'Off' }}</span></td>
            <td class="font-mono text-xs">{{ new Date(report.reported_at).toLocaleString() }}</td>
            <td>
              <span v-for="flag in report.flags" :key="flag" class="badge badge-xs badge-warning mr-1">{{ flag }}</span>
              <span v-if="!report.flags.length" class="console-muted text-[10px]">—</span>
            </td>
          </tr>
          <tr v-if="!proUsage.length"><td colspan="8" class="h-20 text-center text-xs console-muted">No Pro usage reported yet.</td></tr>
        </tbody>
      </table>
    </ScrollRegion>
  </section>
</template>
