import { PLAN_FOR_FEATURE, planAllows } from '~/types/api'
import type { PlanFeature } from '~/types/api'

/** What the server's licence plan unlocks. The server enforces it; the console locks and explains instead of offering what would answer 402. */
export function useEntitlements() {
  const ui = useUiStore()
  const plan = computed(() => ui.capabilities?.plan ?? null)
  const allows = (feature: PlanFeature) => planAllows(ui.capabilities, feature)
  const requiredPlan = (feature: PlanFeature) => PLAN_FOR_FEATURE[feature]
  const lapsed = computed(() => plan.value?.lapsed === true)
  return { plan, allows, requiredPlan, lapsed }
}
