import { createHttp, type Http } from '~/services/api/http'
import { ApiError } from '~/types/api'
import { createLiveDriver } from '~/services/api/liveDriver'
import type { Role } from '~/types/api'
import { setApi } from '~/services/api/registry'
import { isPublicPath } from '~/utils/publicPaths'
import { WsTransport } from '~/services/api/wsTransport'

/** Picks the backend once at startup: built-in synthetic data, or the real /api/v1. */
export default defineNuxtPlugin(async (nuxtApp) => {
  const router = useRouter()
  const { mockMode, mockFailureRate, mockRole, apiBase } = useRuntimeConfig().public
  const ui = useUiStore()
  const base = String(apiBase ?? '')
  // The server renders without a role, so the first client render must too: Vue does not patch attributes on a hydration
  // mismatch, so a role known before hydration would leave the server's markup (disabled buttons, no admin links) in place.
  // It is set when the layout and page have hydrated (the layout loads asynchronously, so `app:mounted` is too early), and
  // that re-render patches the page.
  const setRole = (role: Role | null) => nuxtApp.hooks.hookOnce('app:suspense:resolve', () => void (ui.role = role))

  if (mockMode) {
    // Imported on demand so live builds do not ship the simulator.
    const wanted = new URLSearchParams(location.search).get('role') ?? String(mockRole ?? 'admin')
    const role: Role = wanted === 'viewer' || wanted === 'operator' ? wanted : 'admin'
    const params = new URLSearchParams(location.search)
    const without = (params.get('without') ?? '').split(',').filter(Boolean)
    const wantedPlan = params.get('plan')
    const plan = wantedPlan === 'community' || wantedPlan === 'pro' || wantedPlan === 'enterprise' ? wantedPlan : undefined
    const driver = (await import('~/services/api/mockDriver')).createMockDriver({ failureRate: Number(mockFailureRate), role, without, plan, license: params.get('license') === 'lapsed' ? 'lapsed' : 'ok', scheduler: params.get('scheduler') === 'down' ? 'down' : 'alive', definitions: Number(params.get('definitions')) || 0 })
    setApi(driver)
    setRole((await driver.session.current()).role)
    return
  }
  const socketUrl = () => `${new URL(base || '/', location.origin).origin.replace(/^http/, 'ws')}${new URL(base || '/', location.origin).pathname.replace(/\/$/, '')}/api/v1/stream`
  const http = createHttp(base)
  // Any 401 means the session ended: go to the sign-in page, then let the caller see the error.
  const guarded: Http = async (method, path, options) => {
    try {
      return await http(method, path, options)
    } catch (e) {
      // A server that is not set up yet answers every call with 503 `setup_required`: the wizard is the only page.
      if (e instanceof ApiError && e.code === 'setup_required') void router.replace('/setup')
      if (e instanceof ApiError && e.unauthenticated && !isPublicPath(router.currentRoute.value.path)) void router.replace('/login')
      // The role needs two-factor authentication and the account has none yet: the server allows only the security page.
      if (e instanceof ApiError && e.code === 'mfa_enrolment_required') {
        ui.mfaEnrolling = true
        void router.replace('/security')
      }
      throw e
    }
  }
  const signIn = () => void (!isPublicPath(router.currentRoute.value.path) && router.replace('/login'))
  const checkSession = () => void guarded('GET', '/session').catch(() => {}) // a 401 sends the user to /login
  const driver = createLiveDriver(guarded, () => new WsTransport(socketUrl, signIn, checkSession))
  setApi(driver)
  // A reload keeps the cookie but not the role: read it back (a 401 sends the user to /login, which is fine).
  if (!isPublicPath(router.currentRoute.value.path)) {
    const session = await driver.session.current().catch(() => null)
    setRole(session?.role ?? null)
    ui.mfaEnrolling = session?.mfa_enrolling ?? false
  }
})
