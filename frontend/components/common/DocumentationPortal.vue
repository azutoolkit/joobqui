<script setup lang="ts">
import { computed, nextTick, onBeforeUnmount, onMounted, reactive, ref, watch } from 'vue'
import { useRoute, useRouter } from '#imports'
import {
  ArrowLeft,
  ArrowRight,
  BookOpen,
  Check,
  ChevronDown,
  ChevronRight,
  Clock,
  Compass,
  FileText,
  GraduationCap,
  Hash,
  Layers,
  Lightbulb,
  ListChecks,
  Search,
  Shield,
  Sparkles,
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
  type ParsedDoc,
} from '~/utils/documentation'
import type { DocQuadrant, DocRole } from '~/utils/documentationCatalog'

const route = useRoute()
const router = useRouter()

const allDocs = getAllDocumentation()

const searchQuery = ref('')
const selectedQuadrant = ref<DocQuadrant | 'all'>('all')
const selectedRole = ref<DocRole | 'all'>('all')
const searchInputRef = ref<HTMLInputElement | null>(null)
const feedbackGiven = reactive<Record<string, 'yes' | 'no'>>({})

const collapsedSections = reactive<Record<DocQuadrant, boolean>>({
  overview: false,
  tutorials: false,
  'how-to': false,
  reference: false,
  explanation: false,
  runbooks: false,
})

const currentDocId = computed<string>(() => {
  const qDoc = route.query.doc
  if (typeof qDoc === 'string' && qDoc.trim()) {
    return getDocById(qDoc).id
  }
  return 'welcome'
})

const activeDoc = computed<ParsedDoc>(() => getDocById(currentDocId.value))
const adjacentDocs = computed(() => getAdjacentDocs(activeDoc.value.id))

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

const quadrantOrder: DocQuadrant[] = [
  'overview',
  'tutorials',
  'how-to',
  'explanation',
  'reference',
  'runbooks',
]

const docsByQuadrant = computed(() => {
  const grouped: Record<DocQuadrant, ParsedDoc[]> = {
    overview: [],
    tutorials: [],
    'how-to': [],
    reference: [],
    explanation: [],
    runbooks: [],
  }
  for (const doc of allDocs) {
    grouped[doc.quadrant].push(doc)
  }
  return grouped
})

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

function toggleSection(q: DocQuadrant) {
  collapsedSections[q] = !collapsedSections[q]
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

watch(
  () => activeDoc.value.quadrant,
  (q) => {
    collapsedSections[q] = false
  },
  { immediate: true },
)

onMounted(() => {
  window.addEventListener('keydown', onKeydown)
})

onBeforeUnmount(() => {
  window.removeEventListener('keydown', onKeydown)
})
</script>

<template>
  <div class="space-y-6" data-testid="documentation-portal">
    <!-- Top Banner: Search & Diátaxis + Persona Filters -->
    <section class="app-glass relative overflow-hidden rounded-2xl p-5 sm:p-6">
      <div class="flex flex-col gap-4 lg:flex-row lg:items-center lg:justify-between">
        <div class="space-y-1.5">
          <div class="inline-flex items-center gap-2 rounded-full border border-primary/30 bg-primary/10 px-3 py-1 text-xs font-medium text-primary">
            <Sparkles class="size-3.5" />
            <span>Diátaxis Documentation Hub · {{ allDocs.length }} Guides</span>
          </div>
          <h1 class="text-2xl font-bold tracking-tight text-foreground sm:text-3xl">
            JoobQUI Documentation
          </h1>
          <p class="max-w-2xl text-sm text-muted-foreground">
            Hands-on tutorials, goal-oriented how-to playbooks, technical reference contracts, and deep architectural explanations.
          </p>
        </div>

        <!-- Instant Search Input -->
        <div class="w-full lg:max-w-md">
          <div class="relative">
            <Search class="pointer-events-none absolute top-1/2 left-3.5 size-4 -translate-y-1/2 text-muted-foreground" />
            <input
              ref="searchInputRef"
              v-model="searchQuery"
              type="search"
              data-testid="documentation-search-input"
              placeholder="Search tutorials, env vars, CLI, sagas, RBAC..."
              aria-label="Search documentation"
              class="w-full rounded-xl border border-border bg-background/90 py-2.5 pr-16 pl-10 text-sm text-foreground placeholder:text-muted-foreground focus:border-primary focus:outline-none"
            />
            <div class="
              absolute top-1/2 right-2.5 flex -translate-y-1/2 items-center gap-1.5
            ">
              <button
                v-if="searchQuery"
                type="button"
                aria-label="Clear search"
                class="rounded-md p-1 text-muted-foreground hover:bg-accent hover:text-foreground"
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

      <!-- Quadrant & Persona Filter Bar -->
      <div class="mt-5 flex flex-col gap-3 border-t border-border/60 pt-4 sm:flex-row sm:items-center sm:justify-between">
        <!-- Quadrant Pills -->
        <div class="flex flex-wrap items-center gap-1.5" role="group" aria-label="Filter by Diátaxis quadrant">
          <button
            type="button"
            class="rounded-lg border px-2.5 py-1.5 text-xs font-medium transition-colors"
            :class="
              selectedQuadrant === 'all'
                ? 'border-primary bg-primary text-primary-foreground'
                : 'border-border/80 bg-background/60 text-muted-foreground hover:bg-accent hover:text-foreground'
            "
            @click="selectedQuadrant = 'all'"
          >
            All Quadrants
          </button>
          <button
            v-for="q in quadrantOrder"
            :key="q"
            type="button"
            :data-testid="`quadrant-filter-${q}`"
            class="inline-flex items-center gap-1.5 rounded-lg border px-2.5 py-1.5 text-xs font-medium transition-colors"
            :class="
              selectedQuadrant === q
                ? 'border-primary bg-primary text-primary-foreground'
                : 'border-border/80 bg-background/60 text-muted-foreground hover:bg-accent hover:text-foreground'
            "
            @click="selectedQuadrant = selectedQuadrant === q ? 'all' : q"
          >
            <component :is="quadrantIcon(q)" class="size-3.5" />
            <span>{{ QUADRANT_META[q].shortLabel }}</span>
          </button>
        </div>

        <!-- Role Persona Pills -->
        <div class="flex flex-wrap items-center gap-1.5" role="group" aria-label="Filter by role">
          <span class="mr-1 text-[11px] font-medium uppercase tracking-wider text-muted-foreground">
            Role:
          </span>
          <button
            type="button"
            class="rounded-lg border px-2.5 py-1 text-xs font-medium transition-colors"
            :class="
              selectedRole === 'all'
                ? 'border-primary/60 bg-primary/15 text-primary'
                : 'border-border/70 bg-background/50 text-muted-foreground hover:text-foreground'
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
            class="rounded-lg border px-2.5 py-1 text-xs font-medium transition-colors"
            :class="
              selectedRole === roleKey
                ? 'border-primary/60 bg-primary/15 text-primary'
                : 'border-border/70 bg-background/50 text-muted-foreground hover:text-foreground'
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
          <span>Return to active article</span>
        </button>
      </div>

      <div v-if="searchResults.length === 0" class="py-10 text-center">
        <p class="text-sm font-medium text-foreground">No documentation guides matched your filter.</p>
        <p class="mt-1 text-xs text-muted-foreground">
          Try searching for terms like <code class="font-mono text-primary">dead letter</code>, <code class="font-mono text-primary">DATABASE_URL</code>, <code class="font-mono text-primary">saga</code>, or <code class="font-mono text-primary">OIDC</code>.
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
                {{ QUADRANT_META[item.doc.quadrant].label }}
              </span>
              <span class="inline-flex items-center gap-1 text-xs text-muted-foreground">
                <Clock class="size-3" />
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
                docs/{{ item.doc.file }}
              </span>
              <button
                type="button"
                class="inline-flex items-center gap-1 text-xs font-semibold text-primary"
                @click="selectDoc(item.doc.id)"
              >
                <span>Read guide</span>
                <ArrowRight class="size-3.5" />
              </button>
            </div>
          </div>
        </article>
      </div>
    </section>

    <!-- Main 3-Column Documentation Reader -->
    <div class="grid gap-6 lg:grid-cols-12">
      <!-- Left Sidebar: Diátaxis Tree Navigation -->
      <aside class="lg:col-span-3">
        <!-- Mobile Quick Picker -->
        <div class="mb-4 lg:hidden">
          <label for="mobile-doc-select" class="mb-1 block text-xs font-semibold uppercase tracking-wider text-muted-foreground">
            Jump to Guide
          </label>
          <select
            id="mobile-doc-select"
            :value="activeDoc.id"
            class="w-full rounded-xl border border-border bg-card px-3 py-2 text-sm text-foreground"
            @change="selectDoc(($event.target as HTMLSelectElement).value)"
          >
            <optgroup
              v-for="q in quadrantOrder"
              :key="q"
              :label="QUADRANT_META[q].label"
            >
              <option
                v-for="doc in docsByQuadrant[q]"
                :key="doc.id"
                :value="doc.id"
              >
                {{ doc.title }}
              </option>
            </optgroup>
          </select>
        </div>

        <!-- Desktop Sticky Navigation Tree -->
        <nav
          aria-label="Documentation sections"
          class="app-glass hidden space-y-3 rounded-2xl p-3.5 lg:sticky lg:top-20 lg:block lg:max-h-[calc(100vh-6.5rem)] lg:overflow-y-auto"
        >
          <div
            v-for="q in quadrantOrder"
            :key="q"
            class="border-b border-border/50 pb-2.5 last:border-b-0 last:pb-0"
          >
            <button
              type="button"
              class="flex w-full items-center justify-between gap-2 rounded-lg px-2 py-1.5 text-left text-xs font-semibold uppercase tracking-wider text-muted-foreground hover:bg-accent/50 hover:text-foreground"
              @click="toggleSection(q)"
            >
              <span class="inline-flex items-center gap-2">
                <component :is="quadrantIcon(q)" class="size-3.5 text-primary" />
                <span>{{ QUADRANT_META[q].label }}</span>
              </span>
              <ChevronDown v-if="!collapsedSections[q]" class="size-3.5" />
              <ChevronRight v-else class="size-3.5" />
            </button>

            <ul v-if="!collapsedSections[q]" class="mt-1 space-y-0.5 pl-2">
              <li v-for="doc in docsByQuadrant[q]" :key="doc.id">
                <button
                  type="button"
                  :data-testid="`doc-nav-${doc.id}`"
                  class="flex w-full items-center justify-between gap-2 rounded-lg px-2.5 py-1.5 text-left text-xs transition-colors"
                  :class="
                    activeDoc.id === doc.id
                      ? 'bg-primary/15 font-semibold text-primary'
                      : 'text-muted-foreground hover:bg-accent/50 hover:text-foreground'
                  "
                  @click="selectDoc(doc.id)"
                >
                  <span class="truncate">{{ doc.title.replace(/^[\d.]+\s*/, '') }}</span>
                  <span class="shrink-0 font-mono text-[10px] opacity-70">{{ doc.readTimeMinutes }}m</span>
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
                  {{ QUADRANT_META[activeDoc.quadrant].label }}
                </span>

                <span class="inline-flex items-center gap-1 rounded-md border border-border/70 bg-secondary/50 px-2 py-0.5 text-xs text-muted-foreground">
                  <Clock class="size-3" />
                  {{ activeDoc.readTimeMinutes }} min read
                </span>
              </div>

              <span class="font-mono text-xs text-muted-foreground">
                docs/{{ activeDoc.file }}
              </span>
            </div>

            <h2
              data-testid="documentation-article-title"
              class="mt-4 text-2xl font-bold tracking-tight text-foreground sm:text-3xl"
            >
              {{ activeDoc.title }}
            </h2>

            <p class="mt-2.5 text-sm leading-6 text-muted-foreground">
              {{ activeDoc.description }}
            </p>

            <!-- Audience Role Chips -->
            <div class="mt-4 flex flex-wrap items-center gap-1.5">
              <span class="text-[11px] font-medium uppercase tracking-wider text-muted-foreground">
                Recommended for:
              </span>
              <span
                v-for="role in activeDoc.roles"
                :key="role"
                class="rounded-full border border-border bg-secondary/70 px-2.5 py-0.5 text-[11px] font-medium text-foreground"
              >
                {{ ROLE_META[role].label }}
              </span>
            </div>
          </header>

          <!-- Rendered GitBook + Diátaxis Blocks -->
          <div class="mt-6">
            <DocBlockList
              :blocks="activeDoc.blocks"
              :current-file="activeDoc.file"
              @navigate-doc="selectDoc"
            />
          </div>

          <!-- Article Footer: Feedback & Prev/Next Pagination -->
          <footer class="mt-10 space-y-6 border-t border-border/70 pt-6">
            <div class="flex flex-wrap items-center justify-between gap-3 rounded-xl border border-border/70 bg-secondary/35 px-4 py-3">
              <div class="flex items-center gap-2 text-xs text-muted-foreground">
                <ThumbsUp class="size-4 text-primary" />
                <span>Was this documentation guide helpful?</span>
              </div>
              <div class="flex items-center gap-2">
                <template v-if="feedbackGiven[activeDoc.id]">
                  <span class="inline-flex items-center gap-1 text-xs font-medium text-emerald-400">
                    <Check class="size-3.5" />
                    Thank you for your feedback!
                  </span>
                </template>
                <template v-else>
                  <button
                    type="button"
                    class="rounded-lg border border-border bg-background px-3 py-1 text-xs font-medium text-foreground hover:border-primary hover:text-primary"
                    @click="feedbackGiven[activeDoc.id] = 'yes'"
                  >
                    Yes, super clear
                  </button>
                  <button
                    type="button"
                    class="rounded-lg border border-border bg-background px-3 py-1 text-xs font-medium text-muted-foreground hover:text-foreground"
                    @click="feedbackGiven[activeDoc.id] = 'no'"
                  >
                    Needs more detail
                  </button>
                </template>
              </div>
            </div>

            <!-- Prev / Next Navigation Cards -->
            <div class="grid gap-3 sm:grid-cols-2">
              <button
                v-if="adjacentDocs.prev"
                type="button"
                class="group flex flex-col items-start rounded-xl border border-border/80 bg-card/60 p-4 text-left transition-all hover:border-primary/50 hover:bg-accent/40"
                @click="selectDoc(adjacentDocs.prev.id)"
              >
                <span class="inline-flex items-center gap-1 text-xs text-muted-foreground">
                  <ArrowLeft class="size-3.5 transition-transform group-hover:-translate-x-0.5" />
                  Previous Guide
                </span>
                <span class="mt-1 font-semibold text-foreground group-hover:text-primary">
                  {{ adjacentDocs.prev.title }}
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
                  Next Guide
                  <ArrowRight class="size-3.5 transition-transform group-hover:translate-x-0.5" />
                </span>
                <span class="mt-1 font-semibold text-foreground group-hover:text-primary">
                  {{ adjacentDocs.next.title }}
                </span>
              </button>
            </div>
          </footer>
        </article>
      </main>

      <!-- Right Sidebar: On This Page (Table of Contents) & Compass -->
      <aside class="lg:col-span-3">
        <div class="space-y-4 lg:sticky lg:top-20">
          <!-- On This Page Outline -->
          <div class="app-glass rounded-2xl p-4">
            <div class="flex items-center gap-2 border-b border-border/60 pb-2.5">
              <ListChecks class="size-4 text-primary" />
              <h3 class="text-xs font-semibold uppercase tracking-wider text-foreground">
                On This Page
              </h3>
            </div>

            <ul
              v-if="activeDoc.headings.length > 0"
              class="mt-3 max-h-[50vh] space-y-1.5 overflow-y-auto pr-1 text-xs"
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
                  class="block w-full truncate rounded px-1.5 py-1 text-left text-muted-foreground transition-colors hover:bg-accent/50 hover:text-primary"
                  @click="scrollToHeading(heading.id)"
                >
                  {{ heading.text.replace(/`/g, '') }}
                </button>
              </li>
            </ul>
            <p v-else class="mt-3 text-xs text-muted-foreground">
              Select any card or section in this overview to dive deeper.
            </p>
          </div>

          <!-- Diátaxis Quadrant Compass Card -->
          <div class="app-glass rounded-2xl p-4 space-y-2.5">
            <div class="flex items-center gap-2">
              <Layers class="size-4 text-primary" />
              <h3 class="text-xs font-semibold uppercase tracking-wider text-foreground">
                Diátaxis Compass
              </h3>
            </div>
            <p class="text-xs leading-5 text-muted-foreground">
              Not sure where to look? Pick the quadrant that matches your goal right now:
            </p>
            <div class="grid gap-1.5 pt-1">
              <button
                v-for="q in (['tutorials', 'how-to', 'explanation', 'reference', 'runbooks'] as DocQuadrant[])"
                :key="q"
                type="button"
                class="flex items-center justify-between rounded-lg border border-border/70 bg-background/60 px-2.5 py-2 text-left text-xs transition-colors hover:border-primary/40 hover:bg-accent/40"
                @click="selectDoc(q === 'runbooks' ? 'runbooks/local-development' : `${q}/overview`)"
              >
                <div>
                  <div class="font-semibold text-foreground">{{ QUADRANT_META[q].label }}</div>
                  <div class="text-[11px] text-muted-foreground">{{ QUADRANT_META[q].tagline }}</div>
                </div>
                <ArrowRight class="size-3.5 shrink-0 text-primary" />
              </button>
            </div>
          </div>
        </div>
      </aside>
    </div>
  </div>
</template>
