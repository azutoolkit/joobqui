import { defineStore } from 'pinia'
import { computed, ref } from 'vue'
import { getApi } from '~/services/api/registry'
import { ApiError } from '~/types/api'
import type { ArchiveItem, ArchivedRun, ReplayResult } from '~/types/workflowFeatures'
import type { HistoryEvent } from '~/types/workflow'
import { archiveOff } from '~/utils/workflowOps'

const LIST_PAGE = 50
const EVENT_PAGE = 200

/** The archive of finished workflows: a paged list, and one archived run with its events read a page at a time. */
export const useWorkflowArchiveStore = defineStore('workflow-archive', () => {
  const environmentApi = getApi()
  // ---- list -----------------------------------------------------------------------------------------------
  const items = ref<ArchiveItem[]>([])
  const cursor = ref<string | null>(null)
  const listLoading = ref(false)
  const listLoaded = ref(false)
  const listError = ref<string | null>(null)
  /** The routes answered 404: no archive is configured on the server that answers. */
  const notConfigured = ref(false)
  let listToken = 0

  async function loadList(reset = true): Promise<void> {
    const mine = ++listToken
    listLoading.value = true
    try {
      const page = await environmentApi.workflowArchive.list(reset ? undefined : (cursor.value ?? undefined), LIST_PAGE)
      if (mine !== listToken) return
      // Paging is by position, so a run archived in between can shift a row onto two pages: keep each id once.
      const seen = new Set(reset ? [] : items.value.map((i) => i.id))
      items.value = reset ? page.items : [...items.value, ...page.items.filter((i) => !seen.has(i.id))]
      cursor.value = page.next_cursor
      notConfigured.value = false
      listError.value = null
      listLoaded.value = true
    } catch (e) {
      if (mine !== listToken) return
      if (archiveOff(e)) {
        notConfigured.value = true
        listLoaded.value = true
      } else listError.value = e instanceof Error ? e.message : 'Could not load the archive'
    } finally {
      if (mine === listToken) listLoading.value = false
    }
  }

  // ---- one archived run ---------------------------------------------------------------------------------
  const run = ref<ArchivedRun | null>(null)
  const events = ref<HistoryEvent[]>([])
  const nextAfter = ref<number | null>(null)
  const total = ref(0)
  const runLoading = ref(false)
  const eventsLoading = ref(false)
  const runError = ref<string | null>(null)
  /** 404: nothing archived under this id. */
  const missing = ref(false)
  /** 503: the file cannot be read; asking again does not help. */
  const unreadable = ref(false)
  let runToken = 0

  const hasMore = computed(() => nextAfter.value !== null)

  async function open(id: string): Promise<void> {
    const mine = ++runToken
    runLoading.value = true
    run.value = null
    events.value = []
    nextAfter.value = null
    total.value = 0
    missing.value = false
    unreadable.value = false
    runError.value = null
    try {
      const got = await environmentApi.workflowArchive.get(id, undefined, EVENT_PAGE)
      if (mine !== runToken) return
      run.value = got
      events.value = got.events
      nextAfter.value = got.next_after_seq
      total.value = got.events_total
    } catch (e) {
      if (mine !== runToken) return
      if (e instanceof ApiError && e.status === 404) missing.value = true
      else if (e instanceof ApiError && e.status === 503) unreadable.value = true
      else runError.value = e instanceof Error ? e.message : 'Could not load the archived run'
    } finally {
      if (mine === runToken) runLoading.value = false
    }
  }

  /** The next page of events; `after_seq` is the previous page's `next_after_seq`, so no event is read twice. */
  async function loadMoreEvents(): Promise<void> {
    const id = run.value?.id
    const after = nextAfter.value
    if (!id || after === null || eventsLoading.value) return
    const mine = runToken
    eventsLoading.value = true
    try {
      const got = await environmentApi.workflowArchive.get(id, after, EVENT_PAGE)
      if (mine !== runToken) return
      events.value = [...events.value, ...got.events]
      nextAfter.value = got.next_after_seq
      total.value = got.events_total
    } catch (e) {
      if (mine === runToken) runError.value = e instanceof Error ? e.message : 'Could not load more events'
    } finally {
      eventsLoading.value = false
    }
  }

  const replay = (id: string): Promise<ReplayResult> => environmentApi.workflowArchive.replay(id)

  function close(): void {
    runToken++
    run.value = null
    events.value = []
    nextAfter.value = null
  }

  return { items, cursor, listLoading, listLoaded, listError, notConfigured, loadList, run, events, total, nextAfter, hasMore, runLoading, eventsLoading, runError, missing, unreadable, open, loadMoreEvents, replay, close }
})
