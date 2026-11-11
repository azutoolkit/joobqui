<script setup lang="ts">
import type { Capabilities } from '~/types/api'
import { AlertTriangle, Archive, Lock, Bell, BookOpen, Boxes, CalendarClock, CalendarCheck, Cpu, GitBranch, KeyRound, Layers, LayoutDashboard, ListChecks, ScrollText, Settings, ShieldCheck } from 'lucide-vue-next'

defineProps<{ collapsed?: boolean }>()
const emit = defineEmits<{ navigate: [] }>()
const route = useRoute()
const queues = useQueueStore()

const { isAdmin } = useRole()
const ui = useUiStore()
// A page of a feature the plan lacks stays in the menu, locked, so the plan that has it is visible. Only a licensed server reports a plan.
const locked = (item: { feature?: string }) => !!ui.capabilities?.plan && !!item.feature && !ui.supports(item.feature as keyof Capabilities['features'])
const items = computed(() =>
  [
    { to: '/', label: 'Overview', icon: LayoutDashboard, section: 'Operations' },
    { to: '/queues', label: 'Queues', icon: Layers },
    { to: '/jobs', label: 'Jobs', icon: ListChecks },
    { to: '/dlq', label: 'Dead letters', icon: AlertTriangle },
    { to: '/workers', label: 'Workers', icon: Cpu },
    { to: '/schedules', label: 'Schedules', icon: CalendarClock },
    { to: '/alerts', label: 'Alerts', icon: Bell, feature: 'pro' },
    { to: '/workflows', label: 'Workflows', icon: GitBranch, section: 'Workflows', feature: 'workflows' },
    { to: '/workflow-schedules', label: 'Workflow schedules', icon: CalendarCheck, feature: 'workflow_schedules' },
    { to: '/workflow-builds', label: 'Worker builds', icon: Boxes, feature: 'workflow_build_ids' },
    { to: '/workflow-archive', label: 'Workflow archive', icon: Archive },
    { to: '/access', label: 'Access', icon: KeyRound, admin: true, section: 'Instance' },
    { to: '/audit', label: 'Audit', icon: ScrollText, admin: true },
    { to: '/security', label: 'Security', icon: ShieldCheck, sectionFallback: 'Instance' },
    { to: '/settings', label: 'Settings', icon: Settings },
    { to: '/documentation', label: 'Documentation', icon: BookOpen },
  ].filter((item) => !item.admin || isAdmin.value),
)
const active = (to: string) => (to === '/' ? route.path === '/' : route.path.startsWith(to))
</script>

<template>
  <nav aria-label="Main" class="flex flex-col gap-1" :class="collapsed ? 'px-2 pt-3' : 'px-3 py-3'">
    <template v-for="item in items" :key="item.to">
      <div
        v-if="!collapsed && (item.section || (!isAdmin && item.sectionFallback))"
        class="px-2 pb-1.5 pt-4 text-[9px] font-semibold tracking-[.12em] text-foreground uppercase first:pt-1"
      >
        {{ item.section ?? item.sectionFallback }}
      </div>
      <div
        v-else-if="collapsed && (item.section || (!isAdmin && item.sectionFallback)) && item.to !== '/'"
        class="mx-2 my-1.5 border-t border-border/60"
        aria-hidden="true"
      />
      <NuxtLink
        :to="item.to"
        :aria-current="active(item.to) ? 'page' : undefined"
        :title="collapsed ? item.label : undefined"
        class="console-nav-link group relative flex h-9 items-center gap-3 rounded-lg border border-transparent text-xs outline-none focus-visible:ring-2 focus-visible:ring-ring"
        :class="[
          active(item.to)
            ? 'font-medium text-primary'
            : 'text-muted-foreground hover:border-border/70 hover:text-foreground',
          collapsed ? 'justify-center px-0' : 'px-3',
        ]"
        @click="emit('navigate')"
      >
        <component :is="item.icon" class="size-4 shrink-0" aria-hidden="true" />
        <span :class="collapsed ? 'sr-only' : ''">{{ item.label }}</span>
        <Badge v-if="item.to === '/dlq' && queues.totals.dead > 0 && !collapsed" variant="danger" class="ml-auto">{{ queues.totals.dead }}</Badge>
        <Lock v-if="locked(item) && !collapsed" class="ml-auto size-3 text-muted-foreground" aria-label="Not in your plan" :data-testid="`locked-${item.to.slice(1)}`" />
      </NuxtLink>
    </template>
  </nav>
</template>
