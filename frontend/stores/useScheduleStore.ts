import { defineStore } from 'pinia'
import { computed, ref } from 'vue'
import { getApi } from '~/services/api/registry'
import type { Schedule, ScheduleRunResult } from '~/types/schedule'

export const useScheduleStore = defineStore('schedules', () => {
  const environmentApi = getApi()
  const list = ref<Schedule[]>([])
  const loading = ref(false)
  const loaded = ref(false)
  const error = ref<string | null>(null)
  /** Ids with a request in flight, so a control cannot be pressed twice. */
  const busy = ref(new Set<string>())

  const pausedCount = computed(() => list.value.filter((s) => s.paused).length)

  async function load(): Promise<void> {
    loading.value = true
    try {
      list.value = await environmentApi.schedules.list()
      error.value = null
      loaded.value = true
    } catch (e) {
      error.value = e instanceof Error ? e.message : 'Could not load schedules'
    } finally {
      loading.value = false
    }
  }

  function replace(schedule: Schedule): void {
    list.value = list.value.map((s) => (s.id === schedule.id ? schedule : s))
  }

  async function guarded<T>(id: string, action: () => Promise<T>): Promise<T> {
    busy.value = new Set(busy.value).add(id)
    try {
      return await action()
    } finally {
      const next = new Set(busy.value)
      next.delete(id)
      busy.value = next
    }
  }

  /** Pauses or resumes; the row changes when the server confirms (a refused call leaves it as it was and throws). */
  async function setPaused(id: string, paused: boolean): Promise<void> {
    const api = environmentApi.schedules
    replace(await guarded(id, () => (paused ? api.pause(id) : api.resume(id))))
  }

  async function runNow(id: string): Promise<ScheduleRunResult> {
    const result = await guarded(id, () => environmentApi.schedules.run(id))
    replace(result.schedule)
    return result
  }

  return { list, loading, loaded, error, busy, pausedCount, load, setPaused, runNow }
})
