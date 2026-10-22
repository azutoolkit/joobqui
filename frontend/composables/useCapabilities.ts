import type { Capabilities } from '~/types/api'

/** Whether the connected backend supports a feature; pages show a "needs X" state when not. */
export function useCapabilities() {
  const ui = useUiStore()
  const supports = (feature: keyof Capabilities['features']) => ui.supports(feature)
  return { supports, capabilities: computed(() => ui.capabilities), mode: computed(() => ui.mode) }
}
