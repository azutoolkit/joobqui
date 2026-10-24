import { beforeEach, describe, expect, it, vi } from 'vitest'
import { createPinia, setActivePinia } from 'pinia'
import { createMockDriver } from '~/services/api/mockDriver'
import { createLiveDriver } from '~/services/api/liveDriver'
import { toApiError, type Http } from '~/services/api/http'
import { useRole } from '~/composables/useRole'
import { useUiStore } from '~/stores/useUiStore'
import { FORBIDDEN_ROLE_MESSAGE, failureMessage, toastFailure } from '~/utils/errors'
import { ApiError, type Role } from '~/types/api'

const toastError = vi.hoisted(() => vi.fn())
vi.mock('vue-sonner', () => ({ toast: { error: toastError } }))

beforeEach(() => {
  vi.stubGlobal('useRuntimeConfig', () => ({ public: { mockMode: true } }))
  setActivePinia(createPinia())
  toastError.mockClear()
})

describe('useRole', () => {
  const as = (role: Role | null) => {
    useUiStore().role = role
    return useRole()
  }

  it('lets operators and admins operate, and only admins administer', () => {
    const viewer = as('viewer')
    expect([viewer.canOperate.value, viewer.isAdmin.value]).toEqual([false, false])
    const operator = as('operator')
    expect([operator.canOperate.value, operator.isAdmin.value]).toEqual([true, false])
    const admin = as('admin')
    expect([admin.canOperate.value, admin.isAdmin.value]).toEqual([true, true])
  })

  it('treats an unknown role as read only', () => {
    const r = as(null)
    expect(r.role.value).toBeNull()
    expect(r.canOperate.value).toBe(false)
  })

  it('explains a disabled control, and stays silent when it is enabled', () => {
    expect(as('viewer').operatorTitle.value).toBe('Needs the operator role')
    expect(as('operator').operatorTitle.value).toBeUndefined()
  })

  it('follows the store when the role changes', () => {
    const r = as('viewer')
    useUiStore().role = 'operator'
    expect(r.canOperate.value).toBe(true)
  })
})

describe('session role', () => {
  it('the mock driver is admin unless told otherwise', async () => {
    const admin = createMockDriver({ latencyMs: [0, 0] })
    expect((await admin.session.current()).role).toBe('admin')
    const viewer = createMockDriver({ latencyMs: [0, 0], role: 'viewer' })
    expect((await viewer.session.login('a@b.c', 'x')).role).toBe('viewer')
  })

  it('live login posts the credentials, then reads the session for the role', async () => {
    const calls: string[] = []
    const http = (async (method: string, path: string) => {
      calls.push(`${method} ${path}`)
      return method === 'GET' ? { user: 'a@b.c', expires_at: 1, role: 'operator' } : undefined
    }) as Http
    const api = createLiveDriver(http, () => ({}) as never)
    expect(await api.session.login('a@b.c', 'x')).toEqual({ user: 'a@b.c', expires_at: 1, role: 'operator' })
    expect(calls).toEqual(['POST /api/v1/session', 'GET /api/v1/session'])
  })
})

describe('403 forbidden_role', () => {
  const forbidden = () => toApiError({ status: 403, data: { error: { code: 'forbidden_role', message: 'viewers cannot do that' } } })

  it('is recognised from the response body', () => {
    expect(forbidden().forbiddenRole).toBe(true)
    expect(toApiError({ status: 403, data: { error: { code: 'forbidden', message: 'csrf' } } }).forbiddenRole).toBe(false)
  })

  it('replaces the generic failure text with a plain sentence', () => {
    expect(failureMessage('Pause failed', forbidden())).toEqual({ title: FORBIDDEN_ROLE_MESSAGE })
    expect(FORBIDDEN_ROLE_MESSAGE).toBe('Your role does not allow that')
  })

  it('says which role the server needs when it names one', () => {
    const admin = toApiError({ status: 403, data: { error: { code: 'forbidden_role', message: 'This needs the admin role.' } } })
    expect(failureMessage('Delete failed', admin)).toEqual({ title: 'This needs the admin role' })
  })

  it('keeps the generic text for every other error', () => {
    expect(failureMessage('Pause failed', new ApiError('unavailable', 'try later', 503))).toEqual({ title: 'Pause failed', description: 'try later' })
    expect(failureMessage('Pause failed', 'odd')).toEqual({ title: 'Pause failed', description: undefined })
  })

  it('shows the toast', () => {
    toastFailure('Pause failed', forbidden())
    expect(toastError).toHaveBeenCalledWith('Your role does not allow that', undefined)
    toastFailure('Pause failed', new ApiError('unavailable', 'try later', 503))
    expect(toastError).toHaveBeenLastCalledWith('Pause failed', { description: 'try later' })
  })
})
