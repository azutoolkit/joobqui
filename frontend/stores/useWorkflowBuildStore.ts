import { defineStore } from 'pinia'
import { computed, ref } from 'vue'
import { getApi } from '~/services/api/registry'
import { ApiError } from '~/types/api'
import type { BuildSet, PromoteResult, RepinRequest, RepinResult } from '~/types/workflowFeatures'
import { allBuilds } from '~/utils/workflowOps'

/** The worker build sets (compatibility sets of builds) and the admin actions on them. */
export const useWorkflowBuildStore = defineStore('workflow-builds', () => {
  const environmentApi = getApi()
  const sets = ref<BuildSet[]>([])
  const truncated = ref(false)
  /** Sets that still hold open runs (`GET /workflow-builds/pinned`): a set that is absent can have its workers stopped. */
  const pinnedSets = ref<Set<string>>(new Set())
  /** Which workflow the `current` marker is for: a workflow name or `*`. */
  const workflow = ref('*')
  const loading = ref(false)
  const loaded = ref(false)
  const error = ref<string | null>(null)
  const busy = ref(false)
  let token = 0

  const builds = computed(() => allBuilds(sets.value))
  const stalledCount = computed(() => sets.value.filter((s) => s.stalled).length)

  /** Until when polling stays quiet after the server said it was asked too often (a 429 carries Retry-After; the console waits a minute). */
  const backoffUntil = ref(0)
  /** Loads the sets. A quiet refresh (a poll) reads the list only, so it costs one throttled call, not two; a full load also asks which sets still hold runs. The newest request wins; a failed refresh keeps what is on screen. */
  async function load(quiet = false): Promise<void> {
    const mine = ++token
    if (!quiet) loading.value = true
    try {
      const api = environmentApi.workflowBuilds
      // The pinned list only refines the "drained" hint, so its failure does not fail the page.
      const [list, pinned] = await Promise.all([api.list(workflow.value), quiet ? Promise.resolve(null) : api.pinned().catch(() => null)])
      if (mine !== token) return
      sets.value = list.items
      truncated.value = list.truncated
      pinnedSets.value = new Set((pinned?.items ?? list.items.filter((s) => s.pinned > 0)).map((p) => p.set))
      error.value = null
      loaded.value = true
    } catch (e) {
      if (mine !== token) return
      if (e instanceof ApiError && e.status === 429) backoffUntil.value = Date.now() + 60_000
      // A poll that fails keeps the sets on screen and says nothing more than the next full load will.
      if (!quiet || !loaded.value) error.value = e instanceof Error ? e.message : 'Could not load the builds'
    } finally {
      if (mine === token) loading.value = false
    }
  }

  async function guarded<T>(action: () => Promise<T>): Promise<T> {
    busy.value = true
    try {
      return await action()
    } finally {
      busy.value = false
    }
  }

  async function promote(build: string, target: string): Promise<PromoteResult> {
    const result = await guarded(() => environmentApi.workflowBuilds.promote(build, target))
    await load(true)
    return result
  }

  async function retire(build: string, force = false): Promise<void> {
    await guarded(() => environmentApi.workflowBuilds.retire(build, force))
    await load(true)
  }

  /** One batch; the caller asks again while `remaining` is above 0. */
  async function repin(build: string, request: RepinRequest): Promise<RepinResult> {
    const result = await guarded(() => environmentApi.workflowBuilds.repin(build, request))
    await load(true) // the batch already ran and is not safe to repeat: a failed refresh must not look like a failed call
    return result
  }

  return { sets, truncated, pinnedSets, workflow, loading, loaded, error, busy, builds, stalledCount, backoffUntil, load, promote, retire, repin }
})
