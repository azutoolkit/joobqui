import { defineStore } from 'pinia'
import { ref } from 'vue'
import type { ConnectionStatus } from '~/types/events'
import type { Capabilities } from '~/types/api'

export const useUiStore = defineStore('ui', () => {
  const sidebarCollapsed = ref(false)
  const commandOpen = ref(false)
  const connection = ref<ConnectionStatus>('closed')
  const lastEventAt = ref<number | null>(null)
  const capabilities = ref<Capabilities | null>(null)
  const mode = ref<'mock' | 'live'>(useRuntimeConfig().public.mockMode ? 'mock' : 'live')

  function noteEvent(ts: number) {
    lastEventAt.value = ts
  }

  const supports = (feature: keyof Capabilities['features']) => capabilities.value?.features[feature] ?? true

  return { sidebarCollapsed, commandOpen, connection, lastEventAt, capabilities, mode, noteEvent, supports }
})
