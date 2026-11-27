<script setup lang="ts">
import { AlertTriangle, Archive, Bell, BookOpen, Boxes, ExternalLink, CalendarClock, CalendarCheck, Cpu, GitBranch, KeyRound, Layers, LayoutDashboard, ListChecks, ScrollText, Settings, ShieldCheck } from 'lucide-vue-next'

import { DOCS_URL } from '~/utils/links'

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
        class="console-nav-link group relative flex h-9 items-center gap-3 rounded-md border border-transparent text-xs outline-none focus-visible:ring-2 focus-visible:ring-ring"
        :class="[
          active(item.to)
            ? 'font-medium text-foreground'
            : 'text-muted-foreground hover:border-border/70 hover:text-foreground',
          collapsed ? 'justify-center px-0' : 'px-3',
        ]"
        @click="emit('navigate')"
      >
        <component :is="item.icon" class="size-4 shrink-0" aria-hidden="true" />
        <span :class="collapsed ? 'sr-only' : ''">{{ item.label }}</span>
        <Badge v-if="item.to === '/dlq' && queues.totals.dead > 0 && !collapsed" variant="danger" class="ml-auto">{{ queues.totals.dead }}</Badge>
      </NuxtLink>
    </template>
    <!-- The documentation is the public site: it opens in a new tab. -->
    <a
      :href="DOCS_URL" target="_blank" rel="noopener" data-testid="nav-documentation" :title="collapsed ? 'Documentation' : undefined"
      class="console-nav-link group relative flex h-9 items-center gap-3 rounded-md border border-transparent text-xs text-muted-foreground outline-none hover:border-border/70 hover:text-foreground focus-visible:ring-2 focus-visible:ring-ring"
      :class="collapsed ? 'justify-center px-0' : 'px-3'"
      @click="emit('navigate')"
    >
      <BookOpen class="size-4 shrink-0" aria-hidden="true" />
      <span :class="collapsed ? 'sr-only' : ''">Documentation<span class="sr-only"> (opens in a new tab)</span></span>
      <ExternalLink v-if="!collapsed" class="ml-auto size-3 shrink-0" aria-hidden="true" />
    </a>
  </nav>
</template>
