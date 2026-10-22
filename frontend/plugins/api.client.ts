import { createHttp, type Http } from '~/services/api/http'
import { ApiError } from '~/types/api'
import { createLiveDriver } from '~/services/api/liveDriver'
import { setApi } from '~/services/api/registry'
import { WsTransport } from '~/services/api/wsTransport'

/** Picks the backend once at startup: built-in synthetic data, or the real /api/v1. */
export default defineNuxtPlugin(async () => {
  const router = useRouter()
  const { mockMode, mockFailureRate, apiBase } = useRuntimeConfig().public
  const base = String(apiBase ?? '')

  if (mockMode) {
    // Imported on demand so live builds do not ship the simulator.
    setApi((await import('~/services/api/mockDriver')).createMockDriver({ failureRate: Number(mockFailureRate) }))
    return
  }
  const socketUrl = () => `${new URL(base || '/', location.origin).origin.replace(/^http/, 'ws')}${new URL(base || '/', location.origin).pathname.replace(/\/$/, '')}/api/v1/stream`
  const http = createHttp(base)
  // Any 401 means the session ended: go to the sign-in page, then let the caller see the error.
  const guarded: Http = async (method, path, options) => {
    try {
      return await http(method, path, options)
    } catch (e) {
      if (e instanceof ApiError && e.unauthenticated && router.currentRoute.value.path !== '/login') void router.replace('/login')
      throw e
    }
  }
  const signIn = () => void (router.currentRoute.value.path !== '/login' && router.replace('/login'))
  const checkSession = () => void guarded('GET', '/session').catch(() => {}) // a 401 sends the user to /login
  setApi(createLiveDriver(guarded, () => new WsTransport(socketUrl, signIn, checkSession)))
})
