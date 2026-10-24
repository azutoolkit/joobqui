<script setup lang="ts">
import { Search } from 'lucide-vue-next'
import type { Command } from '~/composables/useCommandPalette'
import { createLatest } from '~/utils/latest'

const { open, commands, findWorkflows } = useCommandPalette()
const { canOperate } = useRole()
const blocked = (c: Command) => !!c.needsOperator && !canOperate.value
const found = ref<{ query: string; items: Command[] }>({ query: '', items: [] })
const beginSearch = createLatest()
const query = ref('')
const index = ref(0)

const searching = ref(false)
const results = computed(() => {
  const q = query.value.trim().toLowerCase()
  // Server results only count while they answer what is typed right now.
  const remote = found.value.query === q ? found.value.items : []
  return q ? [...commands.filter((c) => c.label.toLowerCase().includes(q)), ...remote] : commands
})
watch(query, () => (searching.value = query.value.trim().length >= 2)) // synchronous: stale answers are ignored at once
watchDebounced(query, async (text) => {
  const q = text.trim().toLowerCase()
  const current = beginSearch()
  if (q.length < 2) return void (searching.value = false)
  const items = await findWorkflows(q).catch(() => [] as Command[])
  if (!current()) return
  found.value = { query: q, items }
  searching.value = false
}, { debounce: 200 })
watch([query, open], () => (index.value = 0))
watch(index, async () => {
  await nextTick()
  document.getElementById(`cmd-${index.value}`)?.scrollIntoView({ block: 'nearest' })
})

async function run(i: number) {
  const command = results.value[i]
  if (!command || blocked(command)) return
  open.value = false
  query.value = ''
  try {
    await command.run()
  } catch (e) {
    toastFailure(`${command.label} failed`, e)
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
        <input v-model="query" role="combobox" :aria-expanded="results.length > 0" aria-autocomplete="list" aria-controls="palette-list" :aria-activedescendant="results.length ? `cmd-${index}` : undefined" class="h-12 flex-1 bg-transparent text-sm outline-none placeholder:text-muted-foreground" placeholder="Type a command…" autofocus @keydown="onKey" />
      </div>
      <p v-if="results.length === 0" class="px-3 py-6 text-center text-sm text-muted-foreground" role="status">{{ searching ? 'Searching…' : 'No matching command' }}</p>
      <ul id="palette-list" role="listbox" class="max-h-80 overflow-auto p-2">
        <li
          v-for="(c, i) in results"
          :id="`cmd-${i}`"
          :key="c.id"
          role="option"
          :aria-selected="i === index"
          :aria-disabled="blocked(c) || undefined"
          :title="blocked(c) ? NEEDS_OPERATOR : undefined"
          class="flex cursor-pointer items-center gap-3 rounded-md px-3 py-2 text-sm aria-selected:bg-accent aria-disabled:cursor-not-allowed aria-disabled:opacity-50"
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
