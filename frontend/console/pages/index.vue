<script setup lang="ts">
import { ShieldCheck, Server, Users, Crown, ArrowRight } from 'lucide-vue-next'
import { useLicensing } from '../composables/useLicensing'
import { useEnvironment } from '../composables/useEnvironment'
const scope = useEnvironment()
const licensing = useLicensing()
const activeDeployments = computed(() => (licensing.data.value?.deployments ?? []).filter(d => !d.disabled))
const totalReportedUsers = computed(() => activeDeployments.value.reduce((sum, d) => sum + (d.reported_users ?? 0), 0))
useHead({ title: 'License overview · JoobQUI' })
</script>
<template>
  <section class="space-y-6">
    <div class="flex flex-wrap items-start justify-between gap-4">
      <div>
        <p class="console-muted text-[10px] uppercase tracking-wider">License & Deployment Portal</p>
        <h1 class="mt-2 text-2xl font-semibold">Organization license overview</h1>
        <p class="console-muted mt-1 text-xs">Manage your self-hosted license, connected deployments, and organization administrators.</p>
      </div>
      <div class="flex flex-wrap gap-2">
        <NuxtLink to="/licensing" class="btn btn-primary btn-sm">Manage licenses & deployments <ArrowRight class="size-3.5" /></NuxtLink>
        <NuxtLink v-if="scope.identity.value?.platform_admin" to="/platform" class="btn btn-outline btn-sm"><Crown class="size-3.5" /> Platform creator</NuxtLink>
      </div>
    </div>

    <div class="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
      <div class="rounded-lg border border-base-300 bg-base-100 p-5">
        <div class="flex items-center justify-between"><span class="console-muted text-xs">License status</span><ShieldCheck class="size-4 console-muted" /></div>
        <div class="mt-3 text-xl font-semibold capitalize">{{ licensing.data.value?.status ?? 'unlicensed' }}</div>
        <div class="console-muted mt-1 text-xs">{{ licensing.data.value?.eligible ? 'Operational access enabled' : 'Subscription required' }}</div>
      </div>
      <div class="rounded-lg border border-base-300 bg-base-100 p-5">
        <div class="flex items-center justify-between"><span class="console-muted text-xs">Active tier</span><Crown class="size-4 console-muted" /></div>
        <div class="mt-3 text-xl font-semibold uppercase">{{ licensing.data.value?.tier ?? 'none' }}</div>
        <div class="console-muted mt-1 text-xs">{{ licensing.data.value?.sso_allowed ? 'OIDC Single Sign-On included' : 'Local auth + TOTP 2FA' }}</div>
      </div>
      <div class="rounded-lg border border-base-300 bg-base-100 p-5">
        <div class="flex items-center justify-between"><span class="console-muted text-xs">Seat usage (reported / max)</span><Users class="size-4 console-muted" /></div>
        <div class="mt-3 text-xl font-semibold font-mono">{{ totalReportedUsers }} / {{ (licensing.data.value?.max_users ?? 5) === 0 ? '∞' : (licensing.data.value?.max_users ?? 5) }}</div>
        <div class="console-muted mt-1 text-xs">Active user seats per deployment</div>
      </div>
      <div class="rounded-lg border border-base-300 bg-base-100 p-5">
        <div class="flex items-center justify-between"><span class="console-muted text-xs">Connected deployments</span><Server class="size-4 console-muted" /></div>
        <div class="mt-3 text-xl font-semibold font-mono">{{ activeDeployments.length }} / {{ licensing.data.value?.max_deployments ?? 1 }}</div>
        <div class="console-muted mt-1 text-xs">Self-hosted instances reporting</div>
      </div>
    </div>

    <ScrollRegion label="Table, scrolls sideways" class="overflow-auto rounded-lg border border-base-300 bg-base-100">
      <table class="table table-sm">
        <caption class="p-4 text-left text-sm font-semibold">Connected self-hosted deployments</caption>
        <thead><tr><th>Deployment</th><th>Status</th><th>Active Users</th><th>Version</th><th>Last Heartbeat</th><th><span class="sr-only">Open</span></th></tr></thead>
        <tbody>
          <tr v-for="dep in licensing.data.value?.deployments ?? []" :key="dep.id">
            <td><div v-if="dep.name" class="text-xs font-medium">{{ dep.name }}</div><div class="font-mono text-xs console-muted">{{ dep.origin }}</div></td>
            <td><span class="badge badge-xs" :class="dep.disabled ? 'badge-error' : 'badge-success'">{{ dep.disabled ? 'Disabled' : 'Active' }}</span></td>
            <td class="font-mono text-xs">{{ dep.reported_users ?? 0 }} / {{ (licensing.data.value?.max_users ?? 5) === 0 ? '∞' : (licensing.data.value?.max_users ?? 5) }}</td>
            <td class="font-mono text-xs">{{ dep.reported_version || '—' }}</td>
            <td class="font-mono text-xs">{{ dep.last_heartbeat_at ? new Date(dep.last_heartbeat_at).toLocaleString() : 'Awaiting heartbeat' }}</td>
            <td class="text-right"><a v-if="!dep.disabled" :href="`${dep.origin.replace(/\/$/, '')}/ui/`" target="_blank" rel="noopener noreferrer" class="btn btn-outline btn-xs">Open console ↗</a></td>
          </tr>
          <tr v-if="!(licensing.data.value?.deployments?.length)"><td colspan="6" class="h-24 text-center text-xs console-muted">No self-hosted deployments registered yet. Go to <NuxtLink to="/licensing" class="link">Deployments & licensing</NuxtLink> to register one.</td></tr>
        </tbody>
      </table>
    </ScrollRegion>
  </section>
</template>
