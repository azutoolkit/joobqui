<script setup lang="ts">
import { Search } from 'lucide-vue-next'
import { toast } from 'vue-sonner'
import type { Command } from '~/composables/useCommandPalette'

const { open, commands, findWorkflows } = useCommandPalette()
const found = ref<Command[]>([])
const query = ref('')
const index = ref(0)

const results = computed(() => {
  const q = query.value.trim().toLowerCase()
  return q ? [...commands.filter((c) => c.label.toLowerCase().includes(q)), ...found.value] : commands
})
watchDebounced(query, async (text) => {
  const q = text.trim()
  found.value = q.length >= 2 ? await findWorkflows(q).catch(() => []) : []
}, { debounce: 200 })
watch([query, open], () => (index.value = 0))

async function run(i: number) {
  const command = results.value[i]
  if (!command) return
  open.value = false
  query.value = ''
  try {
    await command.run()
  } catch (e) {
    toast.error(`${command.label} failed`, { description: e instanceof Error ? e.message : undefined })
  }
}

function onKey(e: KeyboardEvent) {
  if (e.key === 'ArrowDown') index.value = Math.min(index.value + 1, results.value.length - 1)
  else if (e.key === 'ArrowUp') index.value = Math.max(index.value - 1, 0)
  else if (e.key === 'Enter') void run(index.value)
  else return
  e.preventDefault()
}

useEventListener('keydown', (e: KeyboardEvent) => {
  if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'k') {
    e.preventDefault()
    open.value = !open.value
  }
})
</script>

<template>
  <Dialog v-model:open="open">
    <DialogContent class="gap-0 p-0 sm:max-w-xl">
      <DialogTitle class="sr-only">Command palette</DialogTitle>
      <DialogDescription class="sr-only">Search pages and actions, then press Enter.</DialogDescription>
      <div class="flex items-center gap-2 border-b px-4">
        <Search class="size-4 text-muted-foreground" aria-hidden="true" />
        <input v-model="query" role="combobox" aria-expanded="true" aria-autocomplete="list" aria-controls="palette-list" :aria-activedescendant="results.length ? `cmd-${index}` : undefined" class="h-12 flex-1 bg-transparent text-sm outline-none placeholder:text-muted-foreground" placeholder="Type a command…" autofocus @keydown="onKey" />
      </div>
      <ul id="palette-list" role="listbox" class="max-h-80 overflow-auto p-2">
        <li v-if="results.length === 0" class="px-3 py-6 text-center text-sm text-muted-foreground">No matching command</li>
        <li
          v-for="(c, i) in results"
          :id="`cmd-${i}`"
          :key="c.id"
          role="option"
          :aria-selected="i === index"
          class="flex cursor-pointer items-center gap-3 rounded-md px-3 py-2 text-sm aria-selected:bg-accent"
          @mousemove="index = i"
          @click="run(i)"
        >
          <component :is="c.icon" class="size-4 text-muted-foreground" aria-hidden="true" />
          <span>{{ c.label }}</span>
          <span v-if="c.hint" class="ml-1 text-xs text-muted-foreground">{{ c.hint }}</span>
          <span class="ml-auto text-xs text-muted-foreground">{{ c.group }}</span>
        </li>
      </ul>
    </DialogContent>
  </Dialog>
</template>
