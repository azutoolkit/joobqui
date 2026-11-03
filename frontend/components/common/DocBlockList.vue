<script setup lang="ts">
import { reactive, ref } from 'vue'
import {
  AlertTriangle,
  ArrowRight,
  Check,
  CheckCircle2,
  ChevronDown,
  ChevronRight,
  Copy,
  ExternalLink,
  FileCode2,
  GitBranch,
  Info,
  ShieldAlert,
  Sparkles,
} from 'lucide-vue-next'
import {
  resolveRelativeDocLink,
  type DocBlock,
} from '~/utils/documentation'

const props = defineProps<{
  blocks: DocBlock[]
  currentFile: string
}>()

const emit = defineEmits<{
  navigateDoc: [docId: string, hash?: string]
}>()

const activeTabs = reactive<Record<number, number>>({})
const completedSteps = reactive<Record<string, boolean>>({})
const openDetails = reactive<Record<number, boolean>>({})
const showMermaidRaw = reactive<Record<number, boolean>>({})
const copiedCodeIdx = ref<string | null>(null)

function getActiveTab(blockIdx: number): number {
  return activeTabs[blockIdx] ?? 0
}

function setActiveTab(blockIdx: number, tabIdx: number) {
  activeTabs[blockIdx] = tabIdx
}

function toggleStep(key: string) {
  completedSteps[key] = !completedSteps[key]
}

function toggleDetails(blockIdx: number) {
  openDetails[blockIdx] = !openDetails[blockIdx]
}

function toggleMermaidSource(blockIdx: number) {
  showMermaidRaw[blockIdx] = !showMermaidRaw[blockIdx]
}

async function copyCode(code: string, key: string) {
  try {
    if (typeof navigator !== 'undefined' && navigator.clipboard) {
      await navigator.clipboard.writeText(code)
    }
    copiedCodeIdx.value = key
    setTimeout(() => {
      if (copiedCodeIdx.value === key) copiedCodeIdx.value = null
    }, 1800)
  } catch {
    // ignore clipboard errors in headless environments
  }
}

interface InlineToken {
  type: 'text' | 'code' | 'strong' | 'em' | 'link'
  text: string
  href?: string
  docId?: string | null
  hash?: string
}

function tokenizeInline(raw: string): InlineToken[] {
  const tokens: InlineToken[] = []
  const cleaned = raw
    .replace(/<br\s*\/?>/gi, ' · ')
    .replace(/<\/?(?:p|span)[^>]*>/gi, '')

  const pattern = /(`[^`]+`|\*\*[^*]+\*\*|\[[^\]]+\]\([^)]+\)|<a\s+href=["'][^"']+["'][^>]*>[\s\S]*?<\/a>)/g
  let lastIdx = 0
  let match: RegExpExecArray | null

  while ((match = pattern.exec(cleaned)) !== null) {
    if (match.index > lastIdx) {
      tokens.push({ type: 'text', text: cleaned.slice(lastIdx, match.index) })
    }
    const token = match[0]!
    if (token.startsWith('`') && token.endsWith('`')) {
      tokens.push({ type: 'code', text: token.slice(1, -1) })
    } else if (token.startsWith('**') && token.endsWith('**')) {
      tokens.push({ type: 'strong', text: token.slice(2, -2) })
    } else if (token.startsWith('[')) {
      const m = token.match(/^\[([^\]]+)\]\(([^)]+)\)$/)
      if (m) {
        const label = m[1]!.replace(/`/g, '')
        const href = m[2]!.trim()
        const hashPart = href.includes('#') ? href.split('#')[1] : undefined
        const docId = resolveRelativeDocLink(href, props.currentFile)
        tokens.push({ type: 'link', text: label, href, docId, hash: hashPart })
      } else {
        tokens.push({ type: 'text', text: token })
      }
    } else if (token.startsWith('<a')) {
      const m = token.match(/^<a\s+href=["']([^"']+)["'][^>]*>([\s\S]*?)<\/a>$/i)
      if (m) {
        const href = m[1]!.trim()
        const label = m[2]!.replace(/<\/?[^>]+>/g, '').trim()
        const hashPart = href.includes('#') ? href.split('#')[1] : undefined
        const docId = resolveRelativeDocLink(href, props.currentFile)
        tokens.push({ type: 'link', text: label, href, docId, hash: hashPart })
      } else {
        tokens.push({ type: 'text', text: token })
      }
    }
    lastIdx = pattern.lastIndex
  }

  if (lastIdx < cleaned.length) {
    tokens.push({ type: 'text', text: cleaned.slice(lastIdx) })
  }

  return tokens
}

function handleLinkClick(token: InlineToken, event: MouseEvent) {
  if (token.docId) {
    event.preventDefault()
    emit('navigateDoc', token.docId, token.hash)
  } else if (token.href?.startsWith('#')) {
    event.preventDefault()
    const targetId = token.href.slice(1)
    const el = document.getElementById(targetId)
    el?.scrollIntoView({ behavior: 'smooth', block: 'start' })
  }
}

function handleCardClick(targetDocId: string | null, href: string | null) {
  if (targetDocId) {
    emit('navigateDoc', targetDocId)
  } else if (href && (href.startsWith('http://') || href.startsWith('https://'))) {
    window.open(href, '_blank', 'noopener')
  }
}

function hintConfig(style: 'info' | 'success' | 'warning' | 'danger') {
  switch (style) {
    case 'success':
      return {
        label: 'Tip & Best Practice',
        boxClass: 'border-emerald-500/35 bg-emerald-500/8 text-foreground',
        iconClass: 'text-emerald-400',
        icon: Sparkles,
      }
    case 'warning':
      return {
        label: 'Important Operational Note',
        boxClass: 'border-amber-500/35 bg-amber-500/8 text-foreground',
        iconClass: 'text-amber-400',
        icon: AlertTriangle,
      }
    case 'danger':
      return {
        label: 'Security & Caution',
        boxClass: 'border-rose-500/35 bg-rose-500/8 text-foreground',
        iconClass: 'text-rose-400',
        icon: ShieldAlert,
      }
    default:
      return {
        label: 'Note',
        boxClass: 'border-primary/35 bg-primary/8 text-foreground',
        iconClass: 'text-primary',
        icon: Info,
      }
  }
}
</script>

<template>
  <div class="space-y-5">
    <template v-for="(block, bIdx) in blocks" :key="bIdx">
      <!-- Heading -->
      <component
        :is="block.level === 2 ? 'h2' : block.level === 3 ? 'h3' : 'h4'"
        v-if="block.type === 'heading'"
        :id="block.id"
        class="group scroll-mt-24 font-semibold tracking-tight text-foreground"
        :class="{
          'mt-8 border-b border-border/70 pb-2 text-xl': block.level === 2,
          'mt-6 text-base': block.level === 3,
          'mt-4 text-sm uppercase tracking-wider text-muted-foreground': block.level === 4,
        }"
      >
        <a :href="`#${block.id}`" class="inline-flex items-center gap-2 hover:text-primary">
          <span>{{ block.text.replace(/`/g, '') }}</span>
          <span class="text-xs text-muted-foreground opacity-0 transition-opacity group-hover:opacity-100">#</span>
        </a>
      </component>

      <!-- Paragraph -->
      <p
        v-else-if="block.type === 'paragraph'"
        class="text-sm leading-7 text-foreground/90"
      >
        <template v-for="(tok, tIdx) in tokenizeInline(block.text)" :key="tIdx">
          <code
            v-if="tok.type === 'code'"
            class="rounded-md border border-border/80 bg-secondary/70 px-1.5 py-0.5 font-mono text-[0.8125rem] text-primary"
          >{{ tok.text }}</code>
          <strong v-else-if="tok.type === 'strong'" class="font-semibold text-foreground">{{ tok.text }}</strong>
          <a
            v-else-if="tok.type === 'link'"
            :href="tok.docId ? `?doc=${tok.docId}` : tok.href"
            class="inline-flex items-center gap-1 font-medium text-primary underline decoration-primary/40 underline-offset-4 transition-colors hover:decoration-primary"
            @click="handleLinkClick(tok, $event)"
          >
            <span>{{ tok.text }}</span>
            <ExternalLink v-if="!tok.docId && tok.href?.startsWith('http')" class="size-3" />
          </a>
          <span v-else>{{ tok.text }}</span>
        </template>
      </p>

      <!-- GitBook Hint Callout -->
      <div
        v-else-if="block.type === 'hint'"
        class="rounded-xl border p-4 shadow-xs"
        :class="hintConfig(block.style).boxClass"
      >
        <div class="flex items-start gap-3">
          <component
            :is="hintConfig(block.style).icon"
            class="mt-0.5 size-5 shrink-0"
            :class="hintConfig(block.style).iconClass"
          />
          <div class="min-w-0 flex-1 space-y-1 text-sm leading-6">
            <p class="text-xs font-semibold uppercase tracking-wider" :class="hintConfig(block.style).iconClass">
              {{ hintConfig(block.style).label }}
            </p>
            <p class="text-foreground/90">
              <template v-for="(tok, tIdx) in tokenizeInline(block.text)" :key="tIdx">
                <code
                  v-if="tok.type === 'code'"
                  class="rounded border border-border/80 bg-background/70 px-1.5 py-0.5 font-mono text-xs text-primary"
                >{{ tok.text }}</code>
                <strong v-else-if="tok.type === 'strong'" class="font-semibold text-foreground">{{ tok.text }}</strong>
                <a
                  v-else-if="tok.type === 'link'"
                  :href="tok.docId ? `?doc=${tok.docId}` : tok.href"
                  class="font-medium text-primary underline underline-offset-4"
                  @click="handleLinkClick(tok, $event)"
                >{{ tok.text }}</a>
                <span v-else>{{ tok.text }}</span>
              </template>
            </p>
          </div>
        </div>
      </div>

      <!-- GitBook Cards Grid (<table data-view="cards">) -->
      <div
        v-else-if="block.type === 'cards'"
        class="grid gap-3.5 sm:grid-cols-2"
      >
        <button
          v-for="(card, cIdx) in block.cards"
          :key="cIdx"
          type="button"
          class="group flex flex-col justify-between rounded-xl border border-border/80 bg-card/75 p-4 text-left transition-all hover:-translate-y-0.5 hover:border-primary/50 hover:bg-accent/40 hover:shadow-md"
          @click="handleCardClick(card.targetDocId, card.href)"
        >
          <div class="space-y-2">
            <div class="flex items-start justify-between gap-2">
              <h4 class="font-semibold text-foreground group-hover:text-primary">
                {{ card.title }}
              </h4>
              <span
                v-if="card.badge"
                class="shrink-0 rounded-full border border-border bg-secondary/70 px-2.5 py-0.5 text-[11px] font-medium text-muted-foreground"
              >
                {{ card.badge }}
              </span>
            </div>
            <p v-if="card.body" class="text-xs leading-5 text-muted-foreground">
              {{ card.body }}
            </p>
          </div>
          <div
            v-if="card.targetDocId || card.href"
            class="mt-3 inline-flex items-center gap-1.5 text-xs font-medium text-primary"
          >
            <span>Open guide</span>
            <ArrowRight class="size-3.5 transition-transform group-hover:translate-x-0.5" />
          </div>
        </button>
      </div>

      <!-- GitBook Interactive Stepper ({% stepper %}) -->
      <div
        v-else-if="block.type === 'stepper'"
        class="space-y-4 rounded-2xl border border-border/80 bg-card/45 p-5"
      >
        <div class="flex items-center justify-between border-b border-border/60 pb-3">
          <div class="flex items-center gap-2">
            <span class="inline-flex size-6 items-center justify-center rounded-md bg-primary/15 text-xs font-bold text-primary">
              {{ block.steps.length }}
            </span>
            <span class="text-xs font-semibold uppercase tracking-wider text-muted-foreground">
              Interactive Step-by-Step Guide
            </span>
          </div>
          <span class="text-xs text-muted-foreground">
            Click step numbers to mark progress
          </span>
        </div>

        <ol class="relative space-y-6 before:absolute before:top-3 before:bottom-3 before:left-4 before:w-px before:bg-border/80">
          <li
            v-for="(step, sIdx) in block.steps"
            :key="sIdx"
            class="relative pl-11"
          >
            <button
              type="button"
              :title="completedSteps[`${bIdx}-${sIdx}`] ? 'Mark step incomplete' : 'Mark step complete'"
              class="absolute top-0 left-0 flex size-8 items-center justify-center rounded-full border text-xs font-bold transition-all"
              :class="
                completedSteps[`${bIdx}-${sIdx}`]
                  ? 'border-emerald-500 bg-emerald-500 text-slate-950 shadow-xs'
                  : 'border-primary/50 bg-background text-primary hover:border-primary hover:bg-primary/10'
              "
              @click="toggleStep(`${bIdx}-${sIdx}`)"
            >
              <Check v-if="completedSteps[`${bIdx}-${sIdx}`]" class="size-4" />
              <span v-else>{{ sIdx + 1 }}</span>
            </button>

            <div
              class="rounded-xl border border-border/70 bg-background/60 p-4 transition-opacity"
              :class="{ 'opacity-75': completedSteps[`${bIdx}-${sIdx}`] }"
            >
              <div class="mb-3 flex items-center justify-between gap-2">
                <h4 class="text-base font-semibold text-foreground">
                  {{ step.title.replace(/`/g, '') }}
                </h4>
                <span
                  v-if="completedSteps[`${bIdx}-${sIdx}`]"
                  class="inline-flex items-center gap-1 rounded-full bg-emerald-500/15 px-2.5 py-0.5 text-[11px] font-medium text-emerald-400"
                >
                  <CheckCircle2 class="size-3" /> Done
                </span>
              </div>
              <DocBlockList
                :blocks="step.blocks"
                :current-file="currentFile"
                @navigate-doc="(id, hash) => emit('navigateDoc', id, hash)"
              />
            </div>
          </li>
        </ol>
      </div>

      <!-- GitBook Interactive Tabs ({% tabs %}) -->
      <div
        v-else-if="block.type === 'tabs'"
        class="overflow-hidden rounded-xl border border-border/80 bg-card/60"
      >
        <div
          class="flex flex-wrap gap-1 border-b border-border/70 bg-secondary/40 px-2 pt-2"
          role="tablist"
        >
          <button
            v-for="(tab, tIdx) in block.tabs"
            :key="tIdx"
            type="button"
            role="tab"
            :aria-selected="getActiveTab(bIdx) === tIdx"
            class="rounded-t-lg border-b-2 px-3.5 py-2 text-xs font-semibold transition-colors"
            :class="
              getActiveTab(bIdx) === tIdx
                ? 'border-primary bg-background text-primary'
                : 'border-transparent text-muted-foreground hover:bg-accent/50 hover:text-foreground'
            "
            @click="setActiveTab(bIdx, tIdx)"
          >
            {{ tab.title }}
          </button>
        </div>
        <div
          v-if="block.tabs[getActiveTab(bIdx)]"
          class="p-4"
        >
          <DocBlockList
            :blocks="block.tabs[getActiveTab(bIdx)]!.blocks"
            :current-file="currentFile"
            @navigate-doc="(id, hash) => emit('navigateDoc', id, hash)"
          />
        </div>
      </div>

      <!-- Collapsible Details (<details>) -->
      <div
        v-else-if="block.type === 'details'"
        class="overflow-hidden rounded-xl border border-border/80 bg-card/50"
      >
        <button
          type="button"
          class="flex w-full items-center justify-between gap-3 px-4 py-3 text-left text-sm font-semibold text-foreground transition-colors hover:bg-accent/40"
          @click="toggleDetails(bIdx)"
        >
          <span>{{ block.summary }}</span>
          <ChevronDown
            v-if="openDetails[bIdx]"
            class="size-4 shrink-0 text-muted-foreground"
          />
          <ChevronRight
            v-else
            class="size-4 shrink-0 text-muted-foreground"
          />
        </button>
        <div
          v-if="openDetails[bIdx]"
          class="border-t border-border/60 p-4"
        >
          <DocBlockList
            :blocks="block.blocks"
            :current-file="currentFile"
            @navigate-doc="(id, hash) => emit('navigateDoc', id, hash)"
          />
        </div>
      </div>

      <!-- Mermaid Visual Architecture / Flow Diagram -->
      <div
        v-else-if="block.type === 'mermaid'"
        class="overflow-hidden rounded-xl border border-primary/30 bg-card/80 shadow-xs"
      >
        <div class="flex flex-wrap items-center justify-between gap-2 border-b border-border/70 bg-secondary/50 px-4 py-2.5">
          <div class="flex items-center gap-2">
            <GitBranch class="size-4 text-primary" />
            <span class="text-xs font-semibold text-foreground">
              {{ block.summary.diagramKind }}
            </span>
          </div>
          <div class="flex items-center gap-2">
            <button
              type="button"
              class="rounded-md border border-border bg-background/80 px-2.5 py-1 text-[11px] font-medium text-muted-foreground transition-colors hover:text-foreground"
              @click="toggleMermaidSource(bIdx)"
            >
              {{ showMermaidRaw[bIdx] ? 'Show Visual Flow' : 'View Mermaid Source' }}
            </button>
          </div>
        </div>

        <div v-if="!showMermaidRaw[bIdx]" class="p-4">
          <div
            v-if="block.summary.steps.length > 0"
            class="grid gap-2.5 sm:grid-cols-2"
          >
            <div
              v-for="(edge, eIdx) in block.summary.steps"
              :key="eIdx"
              class="flex items-center justify-between gap-2 rounded-lg border border-border/80 bg-background/70 px-3 py-2 text-xs"
            >
              <span class="font-medium text-foreground">{{ edge.from }}</span>
              <div class="flex flex-col items-center px-1 text-center">
                <span
                  v-if="edge.label"
                  class="max-w-[160px] truncate text-[10px] font-mono text-primary"
                  :title="edge.label"
                >
                  {{ edge.label }}
                </span>
                <ArrowRight class="size-3.5 text-muted-foreground" />
              </div>
              <span class="text-right font-medium text-foreground">{{ edge.to }}</span>
            </div>
          </div>
          <pre
            v-else
            class="overflow-x-auto font-mono text-xs leading-relaxed text-muted-foreground"
          ><code>{{ block.code }}</code></pre>
        </div>

        <pre
          v-else
          class="overflow-x-auto bg-slate-950/90 p-4 font-mono text-xs leading-relaxed text-slate-200"
        ><code>{{ block.code }}</code></pre>
      </div>

      <!-- Code Block -->
      <div
        v-else-if="block.type === 'code'"
        class="overflow-hidden rounded-xl border border-border/80 bg-slate-950 text-slate-100 shadow-xs"
      >
        <div class="flex items-center justify-between gap-2 border-b border-slate-800 bg-slate-900/90 px-4 py-2">
          <div class="flex items-center gap-2">
            <FileCode2 class="size-3.5 text-primary" />
            <span v-if="block.title" class="font-mono text-xs font-medium text-slate-200">
              {{ block.title }}
            </span>
            <span class="rounded bg-slate-800 px-1.5 py-0.5 font-mono text-[10px] uppercase tracking-wider text-slate-400">
              {{ block.language }}
            </span>
          </div>
          <button
            type="button"
            class="inline-flex items-center gap-1.5 rounded-md border border-slate-700/80 bg-slate-800/80 px-2.5 py-1 text-xs font-medium text-slate-300 transition-colors hover:bg-slate-700 hover:text-white"
            @click="copyCode(block.code, `code-${bIdx}`)"
          >
            <Check v-if="copiedCodeIdx === `code-${bIdx}`" class="size-3.5 text-emerald-400" />
            <Copy v-else class="size-3.5" />
            <span>{{ copiedCodeIdx === `code-${bIdx}` ? 'Copied' : 'Copy' }}</span>
          </button>
        </div>
        <pre class="overflow-x-auto p-4 font-mono text-xs leading-6"><code v-if="block.lineNumbers"><span
          v-for="(lineText, lIdx) in block.code.split('\n')"
          :key="lIdx"
          class="table-row"
        ><span class="table-cell pr-4 text-right text-slate-600 select-none">{{ lIdx + 1 }}</span><span class="table-cell">{{ lineText }}</span></span></code><code v-else>{{ block.code }}</code></pre>
      </div>

      <!-- Markdown Table -->
      <div
        v-else-if="block.type === 'table'"
        class="overflow-x-auto rounded-xl border border-border/80 bg-card/50"
      >
        <table class="w-full border-collapse text-left text-xs">
          <thead>
            <tr class="border-b border-border/80 bg-secondary/50">
              <th
                v-for="(header, hIdx) in block.headers"
                :key="hIdx"
                class="px-3.5 py-2.5 font-semibold text-foreground"
              >
                {{ header.replace(/`/g, '') }}
              </th>
            </tr>
          </thead>
          <tbody class="divide-y divide-border/60">
            <tr
              v-for="(row, rIdx) in block.rows"
              :key="rIdx"
              class="transition-colors hover:bg-accent/30"
            >
              <td
                v-for="(cell, cIdx) in row"
                :key="cIdx"
                class="px-3.5 py-2.5 align-top leading-5 text-foreground/90"
              >
                <template v-for="(tok, tIdx) in tokenizeInline(cell)" :key="tIdx">
                  <code
                    v-if="tok.type === 'code'"
                    class="rounded border border-border/80 bg-secondary/70 px-1 py-0.5 font-mono text-[11px] text-primary"
                  >{{ tok.text }}</code>
                  <strong v-else-if="tok.type === 'strong'" class="font-semibold text-foreground">{{ tok.text }}</strong>
                  <a
                    v-else-if="tok.type === 'link'"
                    :href="tok.docId ? `?doc=${tok.docId}` : tok.href"
                    class="font-medium text-primary underline underline-offset-4"
                    @click="handleLinkClick(tok, $event)"
                  >{{ tok.text }}</a>
                  <span v-else>{{ tok.text }}</span>
                </template>
              </td>
            </tr>
          </tbody>
        </table>
      </div>

      <!-- Ordered or Unordered List -->
      <component
        :is="block.ordered ? 'ol' : 'ul'"
        v-else-if="block.type === 'list'"
        class="space-y-2 pl-5 text-sm leading-6 text-foreground/90"
        :class="block.ordered ? 'list-decimal' : 'list-disc marker:text-primary'"
      >
        <li v-for="(item, iIdx) in block.items" :key="iIdx">
          <template v-for="(tok, tIdx) in tokenizeInline(item)" :key="tIdx">
            <code
              v-if="tok.type === 'code'"
              class="rounded-md border border-border/80 bg-secondary/70 px-1.5 py-0.5 font-mono text-xs text-primary"
            >{{ tok.text }}</code>
            <strong v-else-if="tok.type === 'strong'" class="font-semibold text-foreground">{{ tok.text }}</strong>
            <a
              v-else-if="tok.type === 'link'"
              :href="tok.docId ? `?doc=${tok.docId}` : tok.href"
              class="font-medium text-primary underline underline-offset-4"
              @click="handleLinkClick(tok, $event)"
            >{{ tok.text }}</a>
            <span v-else>{{ tok.text }}</span>
          </template>
        </li>
      </component>

      <!-- Blockquote -->
      <blockquote
        v-else-if="block.type === 'quote'"
        class="border-l-4 border-primary/60 bg-secondary/35 py-2.5 pr-4 pl-4 text-sm italic text-muted-foreground rounded-r-lg"
      >
        <template v-for="(tok, tIdx) in tokenizeInline(block.text)" :key="tIdx">
          <code
            v-if="tok.type === 'code'"
            class="rounded border border-border bg-background/70 px-1.5 py-0.5 font-mono text-xs not-italic text-primary"
          >{{ tok.text }}</code>
          <strong v-else-if="tok.type === 'strong'" class="font-semibold not-italic text-foreground">{{ tok.text }}</strong>
          <a
            v-else-if="tok.type === 'link'"
            :href="tok.docId ? `?doc=${tok.docId}` : tok.href"
            class="font-medium not-italic text-primary underline underline-offset-4"
            @click="handleLinkClick(tok, $event)"
          >{{ tok.text }}</a>
          <span v-else>{{ tok.text }}</span>
        </template>
      </blockquote>

      <!-- Horizontal Rule -->
      <hr v-else-if="block.type === 'hr'" class="my-6 border-border/60" />
    </template>
  </div>
</template>
