import { defineStore } from 'pinia'
import { computed, ref } from 'vue'
import { getApi } from '~/services/api/registry'
import type { BackfillRequest, BackfillResult, OverlapPolicy, SchedulerStatus, TriggerResult, WorkflowSchedule, WorkflowScheduleInput } from '~/types/workflowFeatures'

/** Schedules that start workflows (not the JoobQ job schedules of `useScheduleStore`). */
export const useWorkflowScheduleStore = defineStore('workflow-schedules', () => {
  const environmentApi = getApi()
  const list = ref<WorkflowSchedule[]>([])
  const scheduler = ref<SchedulerStatus | null>(null)
  const loading = ref(false)
  const loaded = ref(false)
  const error = ref<string | null>(null)
  /** Ids with a request in flight, so a control cannot be pressed twice. */
  const busy = ref(new Set<string>())

  const activeCount = computed(() => list.value.filter((s) => s.status === 'active').length)
  const pausedCount = computed(() => list.value.filter((s) => s.status === 'paused').length)

  /** Every page of the list (the server holds at most 1000 schedules, 200 to a page). */
  async function allSchedules(): Promise<WorkflowSchedule[]> {
    const all: WorkflowSchedule[] = []
    let cursor: string | undefined
    do {
      const page = await environmentApi.workflowSchedules.list(cursor)
      all.push(...page.items)
      cursor = page.next_cursor ?? undefined
    } while (cursor && all.length < 1000)
    return all
  }

  async function load(): Promise<void> {
    loading.value = true
    try {
      // The banner is worth showing even when it cannot be read, so its failure does not fail the list.
      const [items, status] = await Promise.all([allSchedules(), environmentApi.workflowSchedules.scheduler().catch(() => null)])
      list.value = items
      scheduler.value = status
      error.value = null
      loaded.value = true
    } catch (e) {
      error.value = e instanceof Error ? e.message : 'Could not load the schedules'
    } finally {
      loading.value = false
    }
  }

  async function refreshScheduler(): Promise<void> {
    scheduler.value = await environmentApi.workflowSchedules.scheduler().catch(() => scheduler.value)
  }

  function put(schedule: WorkflowSchedule): void {
    list.value = list.value.some((s) => s.id === schedule.id) ? list.value.map((s) => (s.id === schedule.id ? schedule : s)) : [...list.value, schedule]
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

  /** The call already succeeded and is not safe to repeat, so a failed refresh must not look like a failed call. */
  async function refresh(id: string): Promise<void> {
    await environmentApi.workflowSchedules.get(id).then(put, () => undefined)
  }

  async function create(input: WorkflowScheduleInput): Promise<WorkflowSchedule> {
    const created = await environmentApi.workflowSchedules.create(input)
    put(created)
    return created
  }

  async function update(id: string, input: WorkflowScheduleInput): Promise<WorkflowSchedule> {
    const updated = await guarded(id, () => environmentApi.workflowSchedules.update(id, input))
    put(updated)
    return updated
  }

  async function remove(id: string): Promise<void> {
    await guarded(id, () => environmentApi.workflowSchedules.remove(id))
    list.value = list.value.filter((s) => s.id !== id)
  }

  /** The row changes when the server confirms; a refused call leaves it as it was and throws. */
  async function setPaused(id: string, paused: boolean): Promise<void> {
    const api = environmentApi.workflowSchedules
    put(await guarded(id, () => (paused ? api.pause(id) : api.resume(id))))
  }

  async function trigger(id: string, overlap?: OverlapPolicy): Promise<TriggerResult> {
    const result = await guarded(id, () => environmentApi.workflowSchedules.trigger(id, overlap))
    await refresh(id) // counters and last outcome changed
    return result
  }

  async function backfill(id: string, request: BackfillRequest): Promise<BackfillResult> {
    const result = await guarded(id, () => environmentApi.workflowSchedules.backfill(id, request))
    await refresh(id)
    return result
  }

  return { list, scheduler, loading, loaded, error, busy, activeCount, pausedCount, load, refreshScheduler, create, update, remove, setPaused, trigger, backfill }
})
