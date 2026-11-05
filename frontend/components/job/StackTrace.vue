<script setup lang="ts">
import { Check, ChevronRight, Copy, TriangleAlert } from 'lucide-vue-next'
import { formatTrace, frameLocation, groupFrames, type ParsedTrace } from '~/utils/stack-trace'

/** A job's failure: class and message first, then the frames, the app's own code set apart from libraries and the runtime. */
const props = defineProps<{ trace: ParsedTrace; tone?: 'danger' | 'warning' }>()

const groups = computed(() => groupFrames(props.trace.frames))
const firstApp = computed(() => props.trace.frames.findIndex((f) => f.origin === 'app'))
// Library and runtime runs are folded unless the trace has no app frame to show.
const opened = ref(new Set<number>())
const isOpen = (g: number) => opened.value.has(g) || firstApp.value === -1
function toggle(g: number) {
  const next = new Set(opened.value)
  next.has(g) ? next.delete(g) : next.add(g)
  opened.value = next
}

const ORIGIN_LABEL = { app: 'app', library: 'library', stdlib: 'runtime' } as const
const label = (n: number, kinds: Set<string>) => `${n} ${kinds.has('library') ? (kinds.has('stdlib') ? 'library and runtime' : 'library') : 'runtime'} frame${n === 1 ? '' : 's'}`

const copied = ref(false)
async function copy() {
  try {
    await navigator.clipboard.writeText(formatTrace(props.trace))
    copied.value = true
    setTimeout(() => (copied.value = false), 1500)
  } catch {
    // clipboard unavailable (insecure context): the trace is still selectable
  }
}
const toneClass = computed(() => (props.tone === 'warning' ? 'border-warning/40 bg-warning/10' : 'border-danger/40 bg-danger/10'))
const accent = computed(() => (props.tone === 'warning' ? 'text-warning' : 'text-danger'))
</script>

<template>
  <section class="overflow-hidden rounded-lg border" :class="toneClass" aria-label="Error and stack trace" data-testid="stack-trace">
    <header class="flex items-start gap-3 p-3">
      <TriangleAlert class="mt-0.5 size-4 shrink-0" :class="accent" aria-hidden="true" />
      <div class="min-w-0 flex-1">
        <div class="flex flex-wrap items-center gap-2">
          <p class="break-all font-mono text-sm font-semibold" :class="accent" data-testid="stack-trace-class">{{ trace.errorClass ?? 'Error' }}</p>
          <Badge variant="outline" class="font-mono text-[10px] uppercase">{{ trace.language }}</Badge>
        </div>
        <p v-if="trace.message" class="mt-1 whitespace-pre-wrap break-words text-sm text-foreground" data-testid="stack-trace-message">{{ trace.message }}</p>
        <p v-if="trace.cause" class="mt-1 break-words text-xs text-muted-foreground">Caused by: {{ trace.cause.replace(/^Caused by:\s*/i, '') }}</p>
      </div>
      <Button variant="outline" size="sm" class="shrink-0 bg-background/70" :aria-label="copied ? 'Copied' : 'Copy stack trace'" @click="copy">
        <Check v-if="copied" /><Copy v-else /> {{ copied ? 'Copied' : 'Copy' }}
      </Button>
    </header>

    <ol v-if="trace.frames.length" class="max-h-[50vh] overflow-auto border-t bg-background/80 py-1 font-mono text-xs" data-testid="stack-frames">
      <template v-for="(group, g) in groups" :key="g">
        <template v-if="group.app || isOpen(g)">
          <li
            v-for="{ frame, index } in group.frames"
            :key="index"
            class="grid grid-cols-[2.25rem_minmax(0,1fr)] gap-x-1 border-l-2 px-2 py-1"
            :class="frame.origin === 'app' ? 'border-primary bg-primary/5 text-foreground' : 'border-transparent text-muted-foreground'"
            :data-origin="frame.origin"
            :data-testid="`stack-frame-${index}`"
          >
            <span class="select-none text-right tabular-nums text-muted-foreground/70">{{ index }}</span>
            <span class="min-w-0">
              <span v-if="frame.fn" class="break-all" :class="frame.origin === 'app' && 'font-semibold'">{{ frame.fn }}</span>
              <span class="block break-all" :class="frame.origin === 'app' ? 'text-primary' : 'opacity-80'">{{ frameLocation(frame) }}<span v-if="frame.origin !== 'app'" class="ml-2 rounded border px-1 text-[10px] uppercase tracking-wide">{{ ORIGIN_LABEL[frame.origin] }}</span></span>
            </span>
          </li>
          <li v-if="!group.app && firstApp !== -1" class="px-2">
            <button type="button" class="ml-10 text-[11px] text-muted-foreground underline-offset-2 hover:underline" @click="toggle(g)">Hide {{ label(group.frames.length, new Set(group.frames.map((f) => f.frame.origin))) }}</button>
          </li>
        </template>
        <li v-else>
          <button
            type="button"
            class="flex w-full items-center gap-1.5 px-2 py-1 pl-12 text-left text-[11px] text-muted-foreground hover:bg-muted/50 hover:text-foreground"
            :aria-expanded="false"
            @click="toggle(g)"
          >
            <ChevronRight class="size-3" aria-hidden="true" /> {{ label(group.frames.length, new Set(group.frames.map((f) => f.frame.origin))) }}
          </button>
        </li>
      </template>
    </ol>
    <pre v-else-if="trace.raw && trace.raw !== trace.message" class="max-h-[40vh] overflow-auto border-t bg-background/80 p-3 font-mono text-xs" tabindex="0">{{ trace.raw }}</pre>
  </section>
</template>
