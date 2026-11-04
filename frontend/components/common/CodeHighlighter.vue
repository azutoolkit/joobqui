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
  comment: 'italic text-slate-400 dark:text-slate-500',
  string: 'text-emerald-700 dark:text-emerald-400',
  symbol: 'text-rose-600 dark:text-rose-400',
  keyword: 'font-semibold text-violet-600 dark:text-violet-400',
  type: 'font-medium text-amber-700 dark:text-amber-300',
  function: 'text-sky-700 dark:text-sky-300',
  property: 'text-indigo-600 dark:text-indigo-300',
  number: 'text-orange-600 dark:text-orange-300',
  operator: 'text-cyan-700 dark:text-cyan-400',
  punctuation: 'text-slate-500 dark:text-slate-400',
  plain: 'text-slate-800 dark:text-slate-100',
}
</script>

<template>
  <div
    class="group relative overflow-hidden rounded-xl border border-slate-200/90 bg-slate-50/95 text-slate-800 shadow-xs transition-colors dark:border-slate-800/90 dark:bg-[#0b1020] dark:text-slate-100"
    :data-theme="isDark ? 'dark' : 'light'"
  >
    <div
      v-if="showHeader"
      class="flex flex-wrap items-center justify-between gap-2 border-b border-slate-200/80 bg-slate-100/90 px-3.5 py-2 dark:border-slate-800/80 dark:bg-slate-900/85"
    >
      <div class="flex min-w-0 items-center gap-2.5">
        <span class="flex items-center gap-1.5" aria-hidden="true">
          <span class="size-2.5 rounded-full bg-rose-400/80 dark:bg-rose-500/70" />
          <span class="size-2.5 rounded-full bg-amber-400/80 dark:bg-amber-500/70" />
          <span class="size-2.5 rounded-full bg-emerald-400/80 dark:bg-emerald-500/70" />
        </span>
        <span class="h-3.5 w-px bg-slate-300/80 dark:bg-slate-700/80" />
        <FileCode2 class="size-3.5 shrink-0 text-primary" />
        <code class="truncate font-mono text-xs font-medium text-slate-700 dark:text-slate-200">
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
          class="hidden items-center gap-1 rounded-md border border-slate-200/80 bg-white/70 px-2 py-0.5 font-mono text-[10px] text-slate-500 md:inline-flex dark:border-slate-800 dark:bg-slate-950/60 dark:text-slate-400"
          :title="`Syntax theme synced with ${isDark ? 'dark' : 'light'} mode`"
        >
          <Moon v-if="isDark" class="size-3 text-indigo-400" />
          <Sun v-else class="size-3 text-amber-500" />
          <span>{{ isDark ? 'Dark' : 'Light' }}</span>
          <span class="opacity-50">·</span>
          <span>{{ lines.length }} lines</span>
        </span>
        <button
          type="button"
          class="inline-flex h-7 items-center gap-1.5 rounded-md border border-slate-200/90 bg-white/90 px-2.5 text-xs font-medium text-slate-700 shadow-2xs transition-colors hover:bg-slate-100 hover:text-slate-950 dark:border-slate-700/80 dark:bg-slate-800/80 dark:text-slate-200 dark:hover:bg-slate-700 dark:hover:text-white"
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
        class="table-row transition-colors hover:bg-slate-200/55 dark:hover:bg-slate-800/45"
      ><span
        v-if="showLineNumbers"
        class="table-cell w-11 border-r border-slate-200/70 bg-slate-100/50 pr-3 pl-3 text-right font-mono text-[11px] text-slate-400 select-none dark:border-slate-800/70 dark:bg-slate-900/35 dark:text-slate-600"
      >{{ line.lineNumber }}</span><span class="table-cell pr-4 pl-4 whitespace-pre"><template
        v-for="(token, tIdx) in line.tokens"
        :key="tIdx"
      ><span :class="TOKEN_CLASSES[token.type]">{{ token.text }}</span></template></span></div></code></pre>
    </div>
  </div>
</template>
