<script setup lang="ts">
import type { SettingsTab } from '~/utils/settings'

/** The Settings page's categories: a vertical tab list beside the panel (a scrolling row on a narrow screen). */
const props = defineProps<{ tabs: SettingsTab[]; modelValue: string }>()
const emit = defineEmits<{ 'update:modelValue': [id: string] }>()

const sections = computed(() => {
  const out: { title: string; tabs: SettingsTab[] }[] = []
  for (const tab of props.tabs) {
    const last = out[out.length - 1]
    if (last && last.title === tab.section) last.tabs.push(tab)
    else out.push({ title: tab.section, tabs: [tab] })
  }
  return out
})

// The tab the Tab key reaches: the chosen one, or the first while none of the listed ones is chosen (the server's groups are still loading).
const reachable = computed(() => (props.tabs.some((t) => t.id === props.modelValue) ? props.modelValue : props.tabs[0]?.id))

// On a narrow screen the tabs are one scrolling row: keep the chosen one in view.
watch(() => props.modelValue, (id) => nextTick(() => document.getElementById(`settings-tab-${id}`)?.scrollIntoView?.({ block: 'nearest', inline: 'nearest' })), { flush: 'post' })
onMounted(() => document.getElementById(`settings-tab-${props.modelValue}`)?.scrollIntoView?.({ block: 'nearest', inline: 'nearest' }))

/** Arrow keys, Home and End move between the tabs, as a tab list does. */
function move(event: KeyboardEvent) {
  const order = props.tabs.map((t) => t.id)
  const at = order.indexOf(props.modelValue)
  const next = { ArrowDown: at + 1, ArrowRight: at + 1, ArrowUp: at - 1, ArrowLeft: at - 1, Home: 0, End: order.length - 1 }[event.key]
  if (next === undefined || order.length === 0) return
  event.preventDefault()
  const id = order[(next + order.length) % order.length]!
  emit('update:modelValue', id)
  nextTick(() => document.getElementById(`settings-tab-${id}`)?.focus())
}
</script>

<template>
  <nav aria-label="Settings categories" class="min-w-0 lg:sticky lg:top-20 lg:self-start">
    <div role="tablist" aria-orientation="vertical" class="flex gap-1 overflow-x-auto pb-1 lg:flex-col lg:overflow-visible lg:pb-0" @keydown="move">
      <template v-for="section in sections" :key="section.title">
        <p class="hidden px-3 pb-1 pt-4 text-[10px] font-semibold tracking-[.12em] text-muted-foreground uppercase first:pt-0 lg:block" aria-hidden="true">{{ section.title }}</p>
        <button
          v-for="tab in section.tabs" :id="`settings-tab-${tab.id}`" :key="tab.id" type="button" role="tab"
          :aria-selected="tab.id === modelValue" :aria-controls="`settings-panel-${tab.id}`" :tabindex="tab.id === reachable ? 0 : -1"
          :data-testid="`settings-tab-${tab.id}`"
          class="flex h-9 shrink-0 items-center gap-2 rounded-lg border px-3 text-left text-sm whitespace-nowrap outline-none focus-visible:ring-2 focus-visible:ring-ring lg:w-full"
          :class="tab.id === modelValue ? 'border-border bg-muted font-medium text-foreground' : 'border-transparent text-muted-foreground hover:bg-muted/60 hover:text-foreground'"
          @click="emit('update:modelValue', tab.id)"
        >
          <component :is="tab.icon" class="size-4 shrink-0" aria-hidden="true" />
          <span class="flex-1">{{ tab.label }}</span>
          <span v-if="tab.dirty" class="size-2 shrink-0 rounded-full bg-warning" :title="`${tab.dirty} unsaved`" :data-testid="`settings-unsaved-${tab.id}`"><span class="sr-only">{{ tab.dirty }} unsaved</span></span>
        </button>
      </template>
    </div>
  </nav>
</template>
