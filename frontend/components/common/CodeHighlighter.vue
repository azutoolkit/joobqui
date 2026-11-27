<script setup lang="ts">
import { Check, Copy, FileCode2, Moon, Sun } from 'lucide-vue-next'
import { toast } from 'vue-sonner'
import {
  highlightCode,
  SDK_LANGUAGE_META,
  type CodeTokenType,
  type SdkHighlightLang,
} from '~/utils/code-highlight'

const props = withDefaults(
  defineProps<{
    code: string
    language?: SdkHighlightLang
    filename?: string
    showLineNumbers?: boolean
    showHeader?: boolean
  }>(),
  {
    language: 'python',
    filename: '',
    showLineNumbers: true,
    showHeader: true,
  },
)

const colorMode = useColorMode()
const isDark = computed(() => colorMode.value !== 'light')

const lines = computed(() => highlightCode(props.code))
const meta = computed(() => SDK_LANGUAGE_META[props.language] ?? SDK_LANGUAGE_META.python)
const displayFilename = computed(() => props.filename || meta.value.file)

const copied = ref(false)
async function copySnippet() {
  try {
    await navigator.clipboard.writeText(props.code)
    copied.value = true
    toast.success('Copied worker snippet')
    setTimeout(() => {
      copied.value = false
    }, 1800)
  } catch {
    toast.error('Could not copy snippet')
  }
}

const TOKEN_CLASSES: Record<CodeTokenType, string> = {
  comment: 'italic text-slate-600 dark:text-slate-400',
  string: 'text-emerald-700 dark:text-emerald-400',
  symbol: 'text-rose-700 dark:text-rose-400',
  keyword: 'font-semibold text-violet-600 dark:text-violet-400',
  type: 'font-medium text-amber-700 dark:text-amber-300',
  function: 'text-sky-700 dark:text-sky-300',
  property: 'text-indigo-600 dark:text-indigo-300',
  number: 'text-orange-700 dark:text-orange-300',
  operator: 'text-cyan-700 dark:text-cyan-400',
  punctuation: 'text-slate-500 dark:text-slate-400',
  plain: 'text-slate-800 dark:text-slate-100',
}
</script>

<template>
  <div
    class="azu-code-block group relative overflow-hidden rounded-lg border border-border text-slate-800 dark:text-slate-100"
    :data-theme="isDark ? 'dark' : 'light'"
  >
    <div
      v-if="showHeader"
      class="flex flex-wrap items-center justify-between gap-2 border-b border-border bg-muted px-3.5 py-2"
    >
      <div class="flex min-w-0 items-center gap-2.5">
        <FileCode2 class="size-3.5 shrink-0 text-muted-foreground" />
        <code class="truncate font-mono text-xs font-medium text-foreground">
          {{ displayFilename }}
        </code>
        <span
          class="hidden rounded-md border px-1.5 py-0.5 font-mono text-[10px] font-medium sm:inline-flex"
          :class="meta.badgeClass"
        >
          {{ meta.runtime }}
        </span>
      </div>

      <div class="flex items-center gap-2">
        <span
          class="hidden items-center gap-1 rounded-md border border-border bg-card px-2 py-0.5 font-mono text-[10px] text-muted-foreground md:inline-flex"
          :title="`Syntax theme synced with ${isDark ? 'dark' : 'light'} mode`"
        >
          <Moon v-if="isDark" class="size-3" />
          <Sun v-else class="size-3" />
          <span>{{ isDark ? 'Dark' : 'Light' }}</span>
          <span>·</span>
          <span>{{ lines.length }} lines</span>
        </span>
        <button
          type="button"
          class="inline-flex h-7 items-center gap-1.5 rounded-md border border-border bg-card px-2.5 text-xs font-medium text-foreground transition-colors hover:bg-accent"
          @click="copySnippet"
        >
          <Check v-if="copied" class="size-3.5 text-emerald-600 dark:text-emerald-400" />
          <Copy v-else class="size-3.5" />
          <span>{{ copied ? 'Copied' : 'Copy' }}</span>
        </button>
      </div>
    </div>

    <div class="overflow-x-auto py-3">
      <pre class="m-0 font-mono text-xs leading-6" tabindex="0"><code><div
        v-for="line in lines"
        :key="line.lineNumber"
        class="table-row hover:bg-muted"
      ><span
        v-if="showLineNumbers"
        class="table-cell w-11 border-r border-border pr-3 pl-3 text-right font-mono text-[11px] text-muted-foreground select-none"
      >{{ line.lineNumber }}</span><span class="table-cell pr-4 pl-4 whitespace-pre"><template
        v-for="(token, tIdx) in line.tokens"
        :key="tIdx"
      ><span :class="TOKEN_CLASSES[token.type]">{{ token.text }}</span></template></span></div></code></pre>
    </div>
  </div>
</template>
