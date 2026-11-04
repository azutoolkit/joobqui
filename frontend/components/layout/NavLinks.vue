<script setup lang="ts">
import { AlertTriangle, Archive, Bell, BookOpen, Boxes, CalendarClock, CalendarCheck, Cpu, GitBranch, KeyRound, Layers, LayoutDashboard, ListChecks, ScrollText, Settings, ShieldCheck } from 'lucide-vue-next'

defineProps<{ collapsed?: boolean }>()
const emit = defineEmits<{ navigate: [] }>()
const route = useRoute()
const queues = useQueueStore()

const { isAdmin } = useRole()
const items = computed(() =>
  [
    { to: '/', label: 'Overview', icon: LayoutDashboard, section: 'Operations' },
    { to: '/queues', label: 'Queues', icon: Layers },
    { to: '/jobs', label: 'Jobs', icon: ListChecks },
    { to: '/dlq', label: 'Dead letters', icon: AlertTriangle },
    { to: '/workers', label: 'Workers', icon: Cpu },
    { to: '/schedules', label: 'Schedules', icon: CalendarClock },
    { to: '/alerts', label: 'Alerts', icon: Bell },
    { to: '/workflows', label: 'Workflows', icon: GitBranch, section: 'Workflows' },
    { to: '/workflow-schedules', label: 'Workflow schedules', icon: CalendarCheck },
    { to: '/workflow-builds', label: 'Worker builds', icon: Boxes },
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
  <nav aria-label="Main" class="flex flex-col gap-1 p-2">
    <template v-for="item in items" :key="item.to">
      <div
        v-if="!collapsed && (item.section || (!isAdmin && item.sectionFallback))"
        class="px-3 pb-1 pt-3 text-[10px] font-semibold tracking-wider text-muted-foreground/70 uppercase first:pt-1"
      >
        {{ item.section ?? item.sectionFallback }}
      </div>
      <NuxtLink
        :to="item.to"
        :aria-current="active(item.to) ? 'page' : undefined"
        :title="collapsed ? item.label : undefined"
        class="flex items-center gap-3 rounded-md px-3 py-2 text-sm font-medium text-muted-foreground outline-none transition-colors hover:bg-accent hover:text-accent-foreground focus-visible:ring-2 focus-visible:ring-ring aria-[current=page]:bg-accent aria-[current=page]:text-foreground"
        @click="emit('navigate')"
      >
        <component :is="item.icon" class="size-4 shrink-0" aria-hidden="true" />
        <span :class="collapsed ? 'sr-only' : ''">{{ item.label }}</span>
        <Badge v-if="item.to === '/dlq' && queues.totals.dead > 0 && !collapsed" variant="danger" class="ml-auto">{{ queues.totals.dead }}</Badge>
      </NuxtLink>
    </template>
  </nav>
</template>
