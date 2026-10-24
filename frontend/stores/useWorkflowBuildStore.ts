import { defineStore } from 'pinia'
import { computed, ref } from 'vue'
import { getApi } from '~/services/api/registry'
import type { BuildSet, PromoteResult, RepinRequest, RepinResult } from '~/types/workflowFeatures'
import { allBuilds } from '~/utils/workflowOps'

/** The worker build sets (compatibility sets of builds) and the admin actions on them. */
export const useWorkflowBuildStore = defineStore('workflow-builds', () => {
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

  /** Loads the sets (and which still hold runs). The newest request wins; a failed refresh keeps what is on screen. */
  async function load(quiet = false): Promise<void> {
    const mine = ++token
    if (!quiet) loading.value = true
    try {
      const api = getApi().workflowBuilds
      // The pinned list only refines the "drained" hint, so its failure (it is throttled like the list) does not fail the page.
      const [list, pinned] = await Promise.all([api.list(workflow.value), api.pinned().catch(() => null)])
      if (mine !== token) return
      sets.value = list.items
      truncated.value = list.truncated
      pinnedSets.value = new Set((pinned?.items ?? list.items.filter((s) => s.pinned > 0)).map((p) => p.set))
      error.value = null
      loaded.value = true
    } catch (e) {
      if (mine === token) error.value = e instanceof Error ? e.message : 'Could not load the builds'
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
    const result = await guarded(() => getApi().workflowBuilds.promote(build, target))
    await load(true)
    return result
  }

  async function retire(build: string, force = false): Promise<void> {
    await guarded(() => getApi().workflowBuilds.retire(build, force))
    await load(true)
  }

  /** One batch; the caller asks again while `remaining` is above 0. */
  async function repin(build: string, request: RepinRequest): Promise<RepinResult> {
    const result = await guarded(() => getApi().workflowBuilds.repin(build, request))
    await load(true) // the batch already ran and is not safe to repeat: a failed refresh must not look like a failed call
    return result
  }

  return { sets, truncated, pinnedSets, workflow, loading, loaded, error, busy, builds, stalledCount, load, promote, retire, repin }
})
