import { defineStore } from 'pinia'
import { ref } from 'vue'
import type { ConnectionStatus } from '~/types/events'
import { featureOn, type Capabilities, type Role } from '~/types/api'

export const useUiStore = defineStore('ui', () => {
  const sidebarCollapsed = ref(false)
  const commandOpen = ref(false)
  const connection = ref<ConnectionStatus>('closed')
  const lastEventAt = ref<number | null>(null)
  const capabilities = ref<Capabilities | null>(null)
  /** The signed-in caller's role; null until the session has been read. */
  const role = ref<Role | null>(null)
  /** The session may only set up two-factor authentication (its role requires it and it has none yet). */
  const mfaEnrolling = ref(false)
  const mode = ref<'mock' | 'live'>(useRuntimeConfig().public.mockMode ? 'mock' : 'live')

  function noteEvent(ts: number) {
    lastEventAt.value = ts
  }

  const supports = (feature: keyof Capabilities['features']) => featureOn(capabilities.value, feature)

  return { sidebarCollapsed, commandOpen, connection, lastEventAt, capabilities, role, mfaEnrolling, mode, noteEvent, supports }
})
