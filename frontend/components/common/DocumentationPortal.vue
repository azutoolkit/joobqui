<script setup lang="ts">
import { computed, nextTick, onBeforeUnmount, onMounted, reactive, ref } from 'vue'
import { useRoute, useRouter } from '#imports'
import {
  ArrowLeft,
  ArrowRight,
  Bell,
  BookOpen,
  Building2,
  Check,
  Code2,
  Compass,
  Copy,
  FileText,
  GitBranch,
  GraduationCap,
  Hash,
  HeartPulse,
  Home,
  KeyRound,
  Laptop,
  Lightbulb,
  ListChecks,
  Lock,
  Network,
  Plug,
  RadioTower,
  RefreshCw,
  Rocket,
  Search,
  Server,
  Settings,
  Shield,
  ShieldCheck,
  Sliders,
  Sparkles,
  Table,
  Terminal,
  ThumbsUp,
  Wrench,
  X,
} from 'lucide-vue-next'
import {
  QUADRANT_META,
  ROLE_META,
  getAdjacentDocs,
  getAllDocumentation,
  getDocById,
  searchDocumentation,
  type DocBlock,
  type ParsedDoc,
} from '~/utils/documentation'
import type { DocQuadrant, DocRole } from '~/utils/documentationCatalog'
import { useSdkLanguageStore } from '~/stores/sdkLanguage'

const route = useRoute()
const router = useRouter()
const sdkLang = useSdkLanguageStore()

const allDocs = getAllDocumentation()

function blocksContainSdkTabs(blocks: DocBlock[]): boolean {
  for (const b of blocks) {
    if (b.type === 'tabs') {
      const matched = b.tabs.filter((t) => sdkLang.resolveLanguage(t.title) !== null)
      if (b.tabs.length >= 2 && matched.length >= Math.min(2, b.tabs.length)) {
        return true
      }
      // A language group may sit inside another tab group (connect-your-environment's Option B)
      if (b.tabs.some((t) => blocksContainSdkTabs(t.blocks))) return true
    } else if (b.type === 'stepper') {
      for (const s of b.steps) {
        if (blocksContainSdkTabs(s.blocks)) return true
      }
    } else if (b.type === 'details') {
      if (blocksContainSdkTabs(b.blocks)) return true
    }
  }
  return false
}

const searchQuery = ref('')
const selectedQuadrant = ref<DocQuadrant | 'all'>('all')
const selectedRole = ref<DocRole | 'all'>('all')
const searchInputRef = ref<HTMLInputElement | null>(null)
const feedbackGiven = reactive<Record<string, 'yes' | 'no'>>({})
const copiedMarkdown = ref(false)

const currentDocId = computed<string>(() => {
  const qDoc = route.query.doc
  if (typeof qDoc === 'string' && qDoc.trim()) {
    return getDocById(qDoc).id
  }
  return 'welcome'
})

const activeDoc = computed<ParsedDoc>(() => getDocById(currentDocId.value))
const adjacentDocs = computed(() => getAdjacentDocs(activeDoc.value.id))
const hasSdkTabs = computed(() => blocksContainSdkTabs(activeDoc.value.blocks))

const isSearching = computed(
  () =>
    searchQuery.value.trim().length > 0 ||
    selectedQuadrant.value !== 'all' ||
    selectedRole.value !== 'all',
)

const searchResults = computed(() =>
  searchDocumentation(searchQuery.value, {
    quadrant: selectedQuadrant.value,
    role: selectedRole.value,
  }),
)

interface NavGroup {
  id: string
  label: string
  quadrants: DocQuadrant[]
  landingDocId: string
  icon: typeof Compass
  docs: ParsedDoc[]
}

const navGroups = computed<NavGroup[]>(() => {
  const byQuadrant = (q: DocQuadrant) => allDocs.filter((d) => d.quadrant === q)
  const tutorials = byQuadrant('tutorials')
  // Put Quick Start, First Workflow, Schedules & Alerts first under Start Here
  const orderedTutorials = [
    ...tutorials.filter((d) => !d.id.endsWith('/overview')),
    ...tutorials.filter((d) => d.id.endsWith('/overview')),
  ]

  return [
    {
      id: 'start-here',
      label: 'Start Here',
      quadrants: ['overview', 'tutorials'],
      landingDocId: 'welcome',
      icon: Rocket,
      docs: [...byQuadrant('overview'), ...orderedTutorials],
    },
    {
      id: 'guides',
      label: 'Guides & Patterns',
      quadrants: ['how-to'],
      landingDocId: 'how-to/overview',
      icon: Wrench,
      docs: byQuadrant('how-to'),
    },
    {
      id: 'concepts',
      label: 'Core Concepts',
      quadrants: ['explanation'],
      landingDocId: 'explanation/overview',
      icon: Lightbulb,
      docs: byQuadrant('explanation'),
    },
    {
      id: 'reference',
      label: 'Reference',
      quadrants: ['reference'],
      landingDocId: 'reference/overview',
      icon: BookOpen,
      docs: byQuadrant('reference'),
    },
    {
      id: 'maintainers',
      label: 'Maintainers',
      quadrants: ['runbooks'],
      landingDocId: 'runbooks/local-development',
      icon: Shield,
      docs: byQuadrant('runbooks'),
    },
  ]
})

const quadrantOrder: DocQuadrant[] = [
  'overview',
  'tutorials',
  'how-to',
  'explanation',
  'reference',
  'runbooks',
]

function docIcon(iconName: string) {
  switch (iconName) {
    case 'hand-wave':
      return Home
    case 'rocket':
      return Rocket
    case 'diagram-project':
    case 'timeline':
      return GitBranch
    case 'bell':
      return Bell
    case 'graduation-cap':
      return GraduationCap
    case 'screwdriver-wrench':
      return Wrench
    case 'plug':
      return Plug
    case 'sliders':
      return Sliders
    case 'arrows-rotate':
      return RefreshCw
    case 'lock':
      return Lock
    case 'kit-medical':
      return HeartPulse
    case 'user-shield':
      return ShieldCheck
    case 'server':
      return Server
    case 'lightbulb':
      return Lightbulb
    case 'sitemap':
      return Compass
    case 'shield-halved':
      return Shield
    case 'book-open':
      return BookOpen
    case 'terminal':
      return Terminal
    case 'code':
      return Code2
    case 'gears':
      return Settings
    case 'table-cells':
      return Table
    case 'laptop-code':
      return Laptop
    case 'tower-observation':
      return RadioTower
    case 'building-shield':
      return Building2
    case 'network-wired':
      return Network
    case 'key':
      return KeyRound
    default:
      return FileText
  }
}

function quadrantIcon(quadrant: DocQuadrant) {
  switch (quadrant) {
    case 'overview':
      return Compass
    case 'tutorials':
      return GraduationCap
    case 'how-to':
      return Wrench
    case 'reference':
      return BookOpen
    case 'explanation':
      return Lightbulb
    case 'runbooks':
      return Shield
  }
}

async function selectDoc(docId: string, hash?: string) {
  searchQuery.value = ''
  selectedQuadrant.value = 'all'
  selectedRole.value = 'all'

  await router.replace({
    path: route.path,
    query: { ...route.query, doc: docId },
  })

  await nextTick()
  if (hash) {
    const el = document.getElementById(hash)
    if (el) {
      el.scrollIntoView({ behavior: 'smooth', block: 'start' })
      return
    }
  }
  if (typeof window !== 'undefined') {
    window.scrollTo({ top: 0, behavior: 'smooth' })
  }
}

async function copyPageMarkdown() {
  try {
    if (typeof navigator !== 'undefined' && navigator.clipboard) {
      await navigator.clipboard.writeText(activeDoc.value.markdown)
    }
    copiedMarkdown.value = true
    setTimeout(() => {
      copiedMarkdown.value = false
    }, 1800)
  } catch {
    // ignore clipboard errors in headless environments
  }
}

function clearFilters() {
  searchQuery.value = ''
  selectedQuadrant.value = 'all'
  selectedRole.value = 'all'
}

function scrollToHeading(id: string) {
  if (typeof document === 'undefined') return
  const el = document.getElementById(id)
  el?.scrollIntoView({ behavior: 'smooth', block: 'start' })
}

function onKeydown(e: KeyboardEvent) {
  if (
    e.key === '/' &&
    document.activeElement !== searchInputRef.value &&
    !['INPUT', 'TEXTAREA', 'SELECT'].includes((document.activeElement as HTMLElement)?.tagName || '')
  ) {
    e.preventDefault()
    searchInputRef.value?.focus()
  } else if (e.key === 'Escape' && document.activeElement === searchInputRef.value) {
    searchQuery.value = ''
    searchInputRef.value?.blur()
  }
}

onMounted(() => {
  const qLang = route.query.lang
  if (typeof qLang === 'string') {
    const resolved = sdkLang.resolveLanguage(qLang)
    if (resolved) sdkLang.setLanguage(resolved)
  }
  window.addEventListener('keydown', onKeydown)
})

onBeforeUnmount(() => {
  window.removeEventListener('keydown', onKeydown)
})
</script>

<template>
  <div class="space-y-5" data-testid="documentation-portal">
    <!-- Sleek GitBook / docs.joobq.io Top Bar: Section Tabs + Search -->
    <section class="app-glass rounded-2xl px-4 py-3 sm:px-5">
      <div class="flex flex-col gap-3 lg:flex-row lg:items-center lg:justify-between">
        <!-- Top Section Switcher Tabs -->
        <div class="flex flex-wrap items-center gap-1" role="navigation" aria-label="Documentation sections">
          <button
            v-for="group in navGroups"
            :key="group.id"
            type="button"
            class="inline-flex items-center gap-1.5 rounded-lg px-3 py-1.5 text-xs font-semibold transition-all"
            :class="
              group.quadrants.includes(activeDoc.quadrant) && !isSearching
                ? 'bg-primary text-primary-foreground shadow-xs'
                : 'text-muted-foreground hover:bg-accent/60 hover:text-foreground'
            "
            @click="selectDoc(group.landingDocId)"
          >
            <component :is="group.icon" class="size-3.5" />
            <span>{{ group.label }}</span>
          </button>
        </div>

        <!-- Instant Search Input -->
        <div class="flex flex-1 items-center gap-2 lg:max-w-sm">
          <div class="relative w-full">
            <Search class="pointer-events-none absolute top-1/2 left-3 size-3.5 -translate-y-1/2 text-muted-foreground" />
            <input
              ref="searchInputRef"
              v-model="searchQuery"
              type="search"
              data-testid="documentation-search-input"
              placeholder="Search docs, SDK, env vars, sagas..."
              aria-label="Search documentation"
              class="w-full rounded-xl border border-border bg-background/90 py-1.5 pr-12 pl-9 text-xs text-foreground placeholder:text-muted-foreground focus:border-primary focus:outline-none"
            />
            <div class="absolute top-1/2 right-2.5 flex -translate-y-1/2 items-center gap-1">
              <button
                v-if="searchQuery"
                type="button"
                aria-label="Clear search"
                class="rounded p-0.5 text-muted-foreground hover:bg-accent hover:text-foreground"
                @click="searchQuery = ''"
              >
                <X class="size-3.5" />
              </button>
              <kbd
                v-else
                class="hidden rounded border border-border bg-secondary px-1.5 py-0.5 font-mono text-[10px] text-muted-foreground sm:inline-block"
              >/</kbd>
            </div>
          </div>
        </div>
      </div>

      <!-- Compact Filter Pills (visible when searching or filtering, or via quick toggles) -->
      <div class="mt-2.5 flex flex-wrap items-center justify-between gap-2 border-t border-border/50 pt-2.5 text-[11px]">
        <div class="flex flex-wrap items-center gap-1" role="group" aria-label="Filter by Diátaxis quadrant">
          <span class="mr-1 font-medium text-muted-foreground">Filter:</span>
          <button
            type="button"
            class="rounded-md px-2 py-0.5 font-medium transition-colors"
            :class="
              selectedQuadrant === 'all'
                ? 'bg-primary/15 text-primary'
                : 'text-muted-foreground hover:text-foreground'
            "
            @click="selectedQuadrant = 'all'"
          >
            All
          </button>
          <button
            v-for="q in quadrantOrder"
            :key="q"
            type="button"
            :data-testid="`quadrant-filter-${q}`"
            class="rounded-md px-2 py-0.5 font-medium transition-colors"
            :class="
              selectedQuadrant === q
                ? 'bg-primary/15 text-primary'
                : 'text-muted-foreground hover:text-foreground'
            "
            @click="selectedQuadrant = selectedQuadrant === q ? 'all' : q"
          >
            {{ QUADRANT_META[q].shortLabel }}
          </button>
        </div>

        <div class="flex flex-wrap items-center gap-1" role="group" aria-label="Filter by role">
          <span class="mr-1 font-medium text-muted-foreground">Role:</span>
          <button
            type="button"
            class="rounded-md px-2 py-0.5 font-medium transition-colors"
            :class="
              selectedRole === 'all'
                ? 'bg-primary/15 text-primary'
                : 'text-muted-foreground hover:text-foreground'
            "
            @click="selectedRole = 'all'"
          >
            All
          </button>
          <button
            v-for="roleKey in (['developer', 'operator', 'admin', 'creator'] as DocRole[])"
            :key="roleKey"
            type="button"
            :data-testid="`role-filter-${roleKey}`"
            class="rounded-md px-2 py-0.5 font-medium transition-colors"
            :class="
              selectedRole === roleKey
                ? 'bg-primary/15 text-primary'
                : 'text-muted-foreground hover:text-foreground'
            "
            @click="selectedRole = selectedRole === roleKey ? 'all' : roleKey"
          >
            {{ ROLE_META[roleKey].label }}
          </button>
        </div>
      </div>
    </section>

    <!-- Search / Filter Results View -->
    <section
      v-if="isSearching"
      data-testid="documentation-search-results"
      class="app-glass space-y-4 rounded-2xl p-5"
    >
      <div class="flex flex-wrap items-center justify-between gap-2 border-b border-border/60 pb-3">
        <div class="flex items-center gap-2">
          <Search class="size-4 text-primary" />
          <h2 class="text-sm font-semibold text-foreground">
            {{ searchResults.length }} matching {{ searchResults.length === 1 ? 'guide' : 'guides' }}
          </h2>
          <span v-if="searchQuery" class="text-xs text-muted-foreground">
            for "{{ searchQuery }}"
          </span>
        </div>
        <button
          type="button"
          class="inline-flex items-center gap-1 rounded-lg border border-border bg-secondary/60 px-2.5 py-1 text-xs font-medium text-foreground hover:bg-accent"
          @click="clearFilters"
        >
          <X class="size-3.5" />
          <span>Back to reader</span>
        </button>
      </div>

      <div v-if="searchResults.length === 0" class="py-10 text-center">
        <p class="text-sm font-medium text-foreground">No guides matched your search.</p>
        <p class="mt-1 text-xs text-muted-foreground">
          Try searching for <code class="font-mono text-primary">dead letter</code>, <code class="font-mono text-primary">DATABASE_URL</code>, <code class="font-mono text-primary">saga</code>, or <code class="font-mono text-primary">OIDC</code>.
        </p>
      </div>

      <div v-else class="grid gap-3 md:grid-cols-2">
        <article
          v-for="item in searchResults"
          :key="item.doc.id"
          class="group flex flex-col justify-between rounded-xl border border-border/80 bg-background/70 p-4 transition-all hover:border-primary/50 hover:bg-accent/30"
        >
          <div class="space-y-2">
            <div class="flex items-center justify-between gap-2">
              <span
                class="inline-flex items-center gap-1 rounded-md border px-2 py-0.5 text-[11px] font-medium"
                :class="QUADRANT_META[item.doc.quadrant].badgeClass"
              >
                <component :is="quadrantIcon(item.doc.quadrant)" class="size-3" />
                {{ QUADRANT_META[item.doc.quadrant].shortLabel }}
              </span>
              <span class="text-xs text-muted-foreground">
                {{ item.doc.readTimeMinutes }} min read
              </span>
            </div>

            <button
              type="button"
              class="block text-left text-base font-semibold text-foreground group-hover:text-primary"
              @click="selectDoc(item.doc.id)"
            >
              {{ item.doc.title }}
            </button>

            <p class="line-clamp-2 text-xs leading-5 text-muted-foreground">
              {{ item.snippet }}
            </p>
          </div>

          <div class="mt-3 space-y-2 border-t border-border/50 pt-2.5">
            <div v-if="item.matchedHeadings.length > 0" class="flex flex-wrap gap-1.5">
              <button
                v-for="h in item.matchedHeadings"
                :key="h.id"
                type="button"
                class="inline-flex items-center gap-1 rounded-md border border-border/70 bg-secondary/60 px-2 py-0.5 text-[11px] text-muted-foreground hover:border-primary/40 hover:text-primary"
                @click="selectDoc(item.doc.id, h.id)"
              >
                <Hash class="size-2.5" />
                <span class="max-w-[180px] truncate">{{ h.text.replace(/`/g, '') }}</span>
              </button>
            </div>

            <div class="flex items-center justify-between">
              <span class="font-mono text-[11px] text-muted-foreground">
                {{ item.doc.navLabel }}
              </span>
              <button
                type="button"
                class="inline-flex items-center gap-1 text-xs font-semibold text-primary"
                @click="selectDoc(item.doc.id)"
              >
                <span>Open guide</span>
                <ArrowRight class="size-3.5" />
              </button>
            </div>
          </div>
        </article>
      </div>
    </section>

    <!-- Main 3-Column Documentation Reader (docs.joobq.io style) -->
    <div class="grid gap-6 lg:grid-cols-12">
      <!-- Left Sidebar: Clean, Scannable Navigation -->
      <aside class="lg:col-span-3">
        <!-- Mobile Quick Picker -->
        <div class="mb-4 lg:hidden">
          <label for="mobile-doc-select" class="mb-1 block text-xs font-semibold uppercase tracking-wider text-muted-foreground">
            Navigate Documentation
          </label>
          <select
            id="mobile-doc-select"
            :value="activeDoc.id"
            class="w-full rounded-xl border border-border bg-card px-3 py-2 text-sm text-foreground"
            @change="selectDoc(($event.target as HTMLSelectElement).value)"
          >
            <optgroup
              v-for="group in navGroups"
              :key="group.id"
              :label="group.label"
            >
              <option
                v-for="doc in group.docs"
                :key="doc.id"
                :value="doc.id"
              >
                {{ doc.navLabel }}
              </option>
            </optgroup>
          </select>
        </div>

        <!-- Desktop Sticky Navigation Tree -->
        <nav
          aria-label="Documentation navigation"
          class="app-glass hidden space-y-5 rounded-2xl p-4 lg:sticky lg:top-20 lg:block lg:max-h-[calc(100vh-6.5rem)] lg:overflow-y-auto"
        >
          <div
            v-for="group in navGroups"
            :key="group.id"
            class="space-y-1.5"
          >
            <div class="flex items-center gap-1.5 px-2 text-[11px] font-bold uppercase tracking-wider text-muted-foreground">
              <component :is="group.icon" class="size-3.5 text-primary" />
              <span>{{ group.label }}</span>
            </div>

            <ul class="space-y-0.5">
              <li v-for="doc in group.docs" :key="doc.id">
                <button
                  type="button"
                  :data-testid="`doc-nav-${doc.id}`"
                  class="group flex w-full items-center gap-2.5 rounded-lg border-l-2 px-2.5 py-1.5 text-left text-[13px] transition-all"
                  :class="
                    activeDoc.id === doc.id
                      ? 'border-primary bg-primary/12 font-semibold text-primary'
                      : 'border-transparent text-muted-foreground hover:bg-accent/50 hover:text-foreground'
                  "
                  @click="selectDoc(doc.id)"
                >
                  <component
                    :is="docIcon(doc.icon)"
                    class="size-3.5 shrink-0 transition-colors"
                    :class="activeDoc.id === doc.id ? 'text-primary' : 'text-muted-foreground/80 group-hover:text-foreground'"
                  />
                  <span class="leading-snug">{{ doc.navLabel }}</span>
                </button>
              </li>
            </ul>
          </div>
        </nav>
      </aside>

      <!-- Center Column: Active Document Reader -->
      <main class="min-w-0 lg:col-span-6 xl:col-span-6">
        <article
          data-testid="documentation-article"
          class="app-glass rounded-2xl p-6 sm:p-8"
        >
          <!-- Article Header Metadata -->
          <header class="border-b border-border/70 pb-6">
            <div class="flex flex-wrap items-center justify-between gap-2">
              <div class="flex flex-wrap items-center gap-2">
                <span
                  class="inline-flex items-center gap-1.5 rounded-md border px-2.5 py-0.5 text-xs font-semibold"
                  :class="QUADRANT_META[activeDoc.quadrant].badgeClass"
                >
                  <component :is="quadrantIcon(activeDoc.quadrant)" class="size-3.5" />
                  {{ QUADRANT_META[activeDoc.quadrant].shortLabel }}
                </span>

                <span class="text-xs text-muted-foreground">
                  {{ activeDoc.readTimeMinutes }} min read
                </span>
              </div>

              <!-- Copy Markdown button (like docs.joobq.io) -->
              <button
                type="button"
                class="inline-flex items-center gap-1.5 rounded-lg border border-border/80 bg-secondary/50 px-2.5 py-1 text-xs font-medium text-muted-foreground transition-colors hover:bg-accent hover:text-foreground"
                @click="copyPageMarkdown"
              >
                <Check v-if="copiedMarkdown" class="size-3.5 text-emerald-400" />
                <Copy v-else class="size-3.5" />
                <span>{{ copiedMarkdown ? 'Copied Markdown' : 'Copy page' }}</span>
              </button>
            </div>

            <h1
              data-testid="documentation-article-title"
              class="mt-4 text-2xl font-bold tracking-tight text-foreground sm:text-3xl"
            >
              {{ activeDoc.title }}
            </h1>

            <p class="mt-2.5 text-sm leading-6 text-muted-foreground">
              {{ activeDoc.description }}
            </p>
          </header>

          <!-- SDK Language Selector Ribbon -->
          <div
            v-if="hasSdkTabs"
            data-testid="sdk-language-ribbon"
            class="mt-5 flex flex-wrap items-center justify-between gap-2 rounded-xl border border-border/80 bg-secondary/35 px-3 py-2 shadow-xs"
          >
            <div class="flex items-center gap-2">
              <Code2 class="size-4 text-primary" />
              <span class="text-xs font-semibold uppercase tracking-wider text-foreground">Language:</span>
            </div>
            <div class="flex flex-wrap items-center gap-1">
              <button
                v-for="lang in sdkLang.languageList"
                :key="lang.id"
                type="button"
                :data-testid="`sdk-lang-btn-${lang.id}`"
                class="inline-flex items-center gap-1.5 rounded-md px-2.5 py-1 text-xs font-medium transition-all"
                :class="
                  sdkLang.selectedLanguage === lang.id
                    ? 'bg-primary text-primary-foreground font-semibold shadow-xs'
                    : 'text-muted-foreground hover:bg-accent/60 hover:text-foreground'
                "
                @click="sdkLang.setLanguage(lang.id)"
              >
                <span>{{ lang.icon }}</span>
                <span>{{ lang.name }}</span>
              </button>
            </div>
          </div>

          <!-- Rendered GitBook + Diátaxis Blocks -->
          <div class="mt-6">
            <DocBlockList
              :blocks="activeDoc.blocks"
              :current-file="activeDoc.file"
              @navigate-doc="selectDoc"
            />
          </div>

          <!-- Article Footer: Prev/Next Pagination & Feedback -->
          <footer class="mt-10 space-y-5 border-t border-border/70 pt-6">
            <!-- Prev / Next Navigation Cards (GitBook style) -->
            <div class="grid gap-3 sm:grid-cols-2">
              <button
                v-if="adjacentDocs.prev"
                type="button"
                class="group flex flex-col items-start rounded-xl border border-border/80 bg-card/60 p-4 text-left transition-all hover:border-primary/50 hover:bg-accent/40"
                @click="selectDoc(adjacentDocs.prev.id)"
              >
                <span class="inline-flex items-center gap-1 text-xs text-muted-foreground">
                  <ArrowLeft class="size-3.5 transition-transform group-hover:-translate-x-0.5" />
                  Previous
                </span>
                <span class="mt-1 font-semibold text-foreground group-hover:text-primary">
                  {{ adjacentDocs.prev.navLabel }}
                </span>
              </button>
              <div v-else />

              <button
                v-if="adjacentDocs.next"
                type="button"
                class="group flex flex-col items-end rounded-xl border border-border/80 bg-card/60 p-4 text-right transition-all hover:border-primary/50 hover:bg-accent/40"
                @click="selectDoc(adjacentDocs.next.id)"
              >
                <span class="inline-flex items-center gap-1 text-xs text-muted-foreground">
                  Next
                  <ArrowRight class="size-3.5 transition-transform group-hover:translate-x-0.5" />
                </span>
                <span class="mt-1 font-semibold text-foreground group-hover:text-primary">
                  {{ adjacentDocs.next.navLabel }}
                </span>
              </button>
            </div>

            <div class="flex flex-wrap items-center justify-between gap-3 rounded-xl border border-border/60 bg-secondary/30 px-4 py-2.5">
              <div class="flex items-center gap-2 text-xs text-muted-foreground">
                <ThumbsUp class="size-3.5 text-primary" />
                <span>Was this helpful?</span>
              </div>
              <div class="flex items-center gap-2">
                <template v-if="feedbackGiven[activeDoc.id]">
                  <span class="inline-flex items-center gap-1 text-xs font-medium text-emerald-400">
                    <Check class="size-3.5" />
                    Thanks for your feedback!
                  </span>
                </template>
                <template v-else>
                  <button
                    type="button"
                    class="rounded-md border border-border bg-background px-2.5 py-1 text-xs font-medium text-foreground hover:border-primary hover:text-primary"
                    @click="feedbackGiven[activeDoc.id] = 'yes'"
                  >
                    Yes
                  </button>
                  <button
                    type="button"
                    class="rounded-md border border-border bg-background px-2.5 py-1 text-xs font-medium text-muted-foreground hover:text-foreground"
                    @click="feedbackGiven[activeDoc.id] = 'no'"
                  >
                    No
                  </button>
                </template>
              </div>
            </div>
          </footer>
        </article>
      </main>

      <!-- Right Sidebar: On This Page (Table of Contents) -->
      <aside class="lg:col-span-3">
        <div class="space-y-4 lg:sticky lg:top-20">
          <!-- On This Page Outline -->
          <div class="app-glass rounded-2xl p-4">
            <div class="flex items-center gap-2 border-b border-border/60 pb-2.5">
              <ListChecks class="size-4 text-primary" />
              <h3 class="text-xs font-semibold uppercase tracking-wider text-foreground">
                On this page
              </h3>
            </div>

            <ul
              v-if="activeDoc.headings.length > 0"
              class="mt-3 max-h-[55vh] space-y-1 overflow-y-auto pr-1 text-xs"
            >
              <li
                v-for="heading in activeDoc.headings"
                :key="heading.id"
                :class="{
                  'pl-3': heading.level === 3,
                  'pl-5': heading.level === 4,
                }"
              >
                <button
                  type="button"
                  class="block w-full truncate rounded px-2 py-1 text-left text-muted-foreground transition-colors hover:bg-accent/50 hover:text-primary"
                  @click="scrollToHeading(heading.id)"
                >
                  {{ heading.text.replace(/`/g, '') }}
                </button>
              </li>
            </ul>
            <p v-else class="mt-3 text-xs text-muted-foreground">
              Select a card in this guide to jump to a section.
            </p>
          </div>

          <!-- Quick Jump Card -->
          <div class="app-glass rounded-2xl p-4 space-y-2.5">
            <div class="flex items-center gap-2">
              <Sparkles class="size-4 text-primary" />
              <h3 class="text-xs font-semibold uppercase tracking-wider text-foreground">
                Popular Guides
              </h3>
            </div>
            <div class="grid gap-1 pt-0.5">
              <button
                v-for="quick in [
                  { id: 'tutorials/01-first-10-minutes', label: '🚀 Quick Start (10 min)' },
                  { id: 'tutorials/02-your-first-durable-workflow', label: '🔄 First Durable Workflow' },
                  { id: 'how-to/connect-your-environment', label: '🔌 Connect Environment' },
                  { id: 'reference/worker-sdk', label: '💎 Worker SDK Reference' },
                  { id: 'runbooks/local-development', label: '🏗️ Monorepo Architecture' },
                ]"
                :key="quick.id"
                type="button"
                class="flex items-center justify-between rounded-lg px-2.5 py-1.5 text-left text-xs text-muted-foreground transition-colors hover:bg-accent/50 hover:text-foreground"
                @click="selectDoc(quick.id)"
              >
                <span>{{ quick.label }}</span>
                <ArrowRight class="size-3 text-primary" />
              </button>
            </div>
          </div>
        </div>
      </aside>
    </div>
  </div>
</template>
