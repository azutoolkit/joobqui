import { defineStore } from 'pinia'
import { computed, ref } from 'vue'
import { getApi } from '~/services/api/registry'
import { STALE_HEARTBEAT_MS, type WorkerNode } from '~/types/worker'

export const useWorkerStore = defineStore('workers', () => {
  const environmentApi = getApi()
  const byId = ref(new Map<string, WorkerNode>())
  const loading = ref(false)
  const loaded = ref(false)
  const error = ref<string | null>(null)
  const now = ref(Date.now())

  const list = computed(() => [...byId.value.values()].sort((a, b) => a.host.localeCompare(b.host)))
  const isStale = (w: WorkerNode) => now.value - w.last_heartbeat > STALE_HEARTBEAT_MS
  const healthy = computed(() => list.value.filter((w) => !isStale(w)))

  async function load(): Promise<void> {
    loading.value = true
    try {
      byId.value = new Map((await environmentApi.workers.list()).map((w) => [w.id, w]))
      error.value = null
      loaded.value = true
    } catch (e) {
      error.value = e instanceof Error ? e.message : 'Could not load workers'
    } finally {
      loading.value = false
    }
  }

  function heartbeat(worker: WorkerNode): void {
    byId.value = new Map(byId.value).set(worker.id, worker)
  }

  function left(id: string): void {
    const next = new Map(byId.value)
    next.delete(id)
    byId.value = next
  }

  /** Drives staleness: call periodically so "unresponsive" appears without new data. */
  function tickClock(): void {
    now.value = Date.now()
  }

  return { list, healthy, loading, loaded, error, load, heartbeat, left, isStale, tickClock }
})
