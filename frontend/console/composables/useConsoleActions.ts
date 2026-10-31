import { inject, onScopeDispose, provide, shallowRef, toValue, watch, type InjectionKey, type ShallowRef, type MaybeRefOrGetter } from 'vue'
export interface ConsoleAction { id: string; title: string; detail: string; run: () => void | Promise<void> }
const key: InjectionKey<ShallowRef<ConsoleAction[]>> = Symbol('joobqui-console-actions')
// Component-scoped callbacks never enter serialized Nuxt state or browser storage.
export function provideConsoleActions() {
  const actions = shallowRef<ConsoleAction[]>([])
  provide(key, actions)
  return actions
}
export function useConsoleAction(action: ConsoleAction, enabled: MaybeRefOrGetter<boolean> = true) {
  const actions = inject(key)
  if (!actions) throw new Error('Console action provider is missing')
  watch(() => toValue(enabled), value => { actions.value = value ? [...actions.value.filter(row => row.id !== action.id), action] : actions.value.filter(row => row !== action) }, { immediate: true })
  onScopeDispose(() => { actions.value = actions.value.filter(row => row !== action) })
}
