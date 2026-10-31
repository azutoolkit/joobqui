import { defineStore } from 'pinia'
import { computed, ref } from 'vue'
import { getApi } from '~/services/api/registry'
import { DEFAULT_ATTRIBUTE_LIMITS, type AttributeDef, type AttributeLimits, type AttributeType, type WorkflowRetention } from '~/types/workflowFeatures'

/** The registered search-attribute names (the filter builder and the editors are driven by their types) and the retention policy. */
export const useWorkflowAttributeStore = defineStore('workflow-attributes', () => {
  const environmentApi = getApi()
  const items = ref<AttributeDef[]>([])
  const limits = ref<AttributeLimits>(DEFAULT_ATTRIBUTE_LIMITS)
  const loaded = ref(false)
  const loading = ref(false)
  const error = ref<string | null>(null)
  const retention = ref<WorkflowRetention | null>(null)
  let inflight: Promise<void> | null = null

  /** Names a person may search and write: not hidden, not set by the engine only. */
  const searchable = computed(() => items.value.filter((d) => !d.masked))
  const writable = computed(() => items.value.filter((d) => !d.system))
  const byName = (name: string) => items.value.find((d) => d.name === name)

  /** Loads once; concurrent callers share the request. `force` asks again. */
  function load(force = false): Promise<void> {
    if (inflight) return inflight
    if (loaded.value && !force) return Promise.resolve()
    loading.value = true
    inflight = (async () => {
      try {
        const catalog = await environmentApi.workflowAttributes.list()
        items.value = catalog.items
        limits.value = catalog.limits
        error.value = null
        loaded.value = true
      } catch (e) {
        error.value = e instanceof Error ? e.message : 'Could not load the search attributes'
      } finally {
        loading.value = false
        inflight = null
      }
    })()
    return inflight
  }

  /** Admin. The same name and type again is fine; the new name appears in the list. */
  async function register(name: string, type: AttributeType): Promise<AttributeDef> {
    const def = await environmentApi.workflowAttributes.register(name, type)
    items.value = [...items.value.filter((d) => d.name !== def.name), def].sort((a, b) => a.name.localeCompare(b.name))
    return def
  }

  async function loadRetention(): Promise<void> {
    try {
      retention.value = await environmentApi.workflowRetention.get()
    } catch {
      retention.value = null
    }
  }

  return { items, limits, loaded, loading, error, retention, searchable, writable, byName, load, register, loadRetention }
})
