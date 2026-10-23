import { computed } from 'vue'
import { useUiStore } from '~/stores/useUiStore'

export const NEEDS_OPERATOR = 'Needs the operator role'

/** What the signed-in caller may do. The server enforces it (403 forbidden_role); the console disables what would be refused. */
export function useRole() {
  const ui = useUiStore()
  const role = computed(() => ui.role)
  const canOperate = computed(() => ui.role === 'operator' || ui.role === 'admin')
  const isAdmin = computed(() => ui.role === 'admin')
  /** Value for `:title` on a control that changes state. */
  const operatorTitle = computed(() => (canOperate.value ? undefined : NEEDS_OPERATOR))
  return { role, canOperate, isAdmin, operatorTitle }
}
