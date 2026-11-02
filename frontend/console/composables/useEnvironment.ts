import { consoleError } from '../utils/errors'
import type { Environment, Identity, Fleet } from '../types/console'
import { ScopeGate } from '../utils/scope'
import { demoEnvironments, demoIdentity } from '../utils/fixtures'
export class IdentityError extends Error {
  constructor(public code: string, public details?: { challenge?: string; expires_in?: number }) { super(code) }
}
const gate = new ScopeGate()
export function useEnvironment() {
  const identity = useState<Identity | null>('console:identity', () => null)
  const organization = useState('console:organization', () => '')
  const environment = useState('console:environment', () => '')
  const environments = useState<Environment[]>('console:environments', () => [])
  const offset = useState('console:offset', () => 0)
  const nextOffset = useState<number | null>('console:next', () => null)
  const demo = useState('console:demo', () => false)
  const ready = useState('console:ready', () => false)
  const error = useState('console:error', () => '')
  const lastFleet = useState<Fleet | null>('console:last-fleet', () => null)
  const fleetError = useState('console:fleet-error', () => '')
  const environmentsLoading = useState('console:environments-loading', () => false)
  const mfaChallenge = useState('console:mfa-challenge', () => '')
  const capabilities = useState('console:capabilities', () => ({ access_credential_login: false, mfa: false, recovery: false, sso: { enabled: false, name: 'Single sign-on', only: false } }))
  const pending = useState('console:pending', () => false)
  async function api<T>(path: string, options: RequestInit = {}): Promise<T> {
    const version = gate.generation
    const headers = new Headers(options.headers)
    if (organization.value) headers.set('X-Organization-ID', organization.value)
    headers.set('X-Requested-With', 'joobqui')
    if (options.body) headers.set('Content-Type', 'application/json')
    const signal = options.signal ? AbortSignal.any([gate.signal, options.signal]) : gate.signal
    const result = await fetch(path, { ...options, credentials: 'same-origin', headers, signal })
    const data = await result.json()
    if (!gate.current(version)) throw new DOMException('Scope changed', 'AbortError')
    if (!result.ok) {
      if (result.status === 401 && !String(data?.error?.code ?? '').startsWith('mfa_')) { identity.value = null; environments.value = []; gate.reset() }
      throw new IdentityError(data?.error?.code ?? `request_failed_${result.status}`, data?.error?.details)
    }
    return data as T
  }
  async function loadEnvironments() {
    if (identity.value?.mfa_enrolling) return
    const version = gate.generation
    environmentsLoading.value = true
    error.value = ''
    if (demo.value) { environments.value = demoEnvironments(organization.value); nextOffset.value = null; environmentsLoading.value = false; return }
    try {
      const result = await api<{ environments: Environment[]; next_offset: number | null }>(`/v1/environments?offset=${offset.value}`)
      environments.value = result.environments; nextOffset.value = result.next_offset
      if (!environment.value && result.environments[0]?.observation?.reasons?.includes('private_operations_service')) environment.value = result.environments[0].id
    } catch (e) { if ((e as Error).name !== 'AbortError') error.value = consoleError(e) }
    finally { if (gate.current(version)) environmentsLoading.value = false }
  }
  function resetScope() { gate.reset(); lastFleet.value = null; fleetError.value = '';  environment.value = ''; environments.value = []; offset.value = 0; nextOffset.value = null }
  async function initialize(isDemo: boolean) {
    resetScope(); demo.value = isDemo; ready.value = false; error.value = ''
    if (new URLSearchParams(window.location.search).get('mfa') === 'required') { mfaChallenge.value = 'browser'; const url = new URL(window.location.href); url.searchParams.delete('mfa'); history.replaceState(null, '', url.pathname + url.search) }
    if (isDemo) { identity.value = structuredClone(demoIdentity); organization.value = demoIdentity.organization_id }
    else {
      try { capabilities.value = await api<typeof capabilities.value>('/auth/capabilities') } catch { /* An older compatibility server has no capabilities endpoint. */ }
      organization.value = sessionStorage.getItem('joobqui.organization') ?? ''
      try { identity.value = await api<Identity>('/v1/console/session'); organization.value = identity.value.organization_id }
      catch (e) { identity.value = null; if ((e as Error).message !== 'unauthenticated') error.value = consoleError(e) }
    }
    if (identity.value) await loadEnvironments()
    ready.value = true
  }
  async function login(token: string, org: string) {
    pending.value = true; error.value = ''; resetScope(); organization.value = org.trim()
    try {
      identity.value = await api<Identity>('/v1/console/session', { method: 'POST', headers: { Authorization: `Bearer ${token.trim()}` }, body: '{}' })
      organization.value = identity.value.organization_id
      sessionStorage.setItem('joobqui.organization', organization.value)
      await loadEnvironments()
    } catch (e) { if ((e as Error).name !== 'AbortError') error.value = consoleError(e) }
    finally { pending.value = false }
  }
  async function completeLogin(path: string, body: object) {
    pending.value = true; error.value = ''; resetScope(); organization.value = ''
    try {
      identity.value = await api<Identity>(path, { method: 'POST', body: JSON.stringify(body) })
      mfaChallenge.value = ''
      organization.value = identity.value.organization_id
      sessionStorage.setItem('joobqui.organization', organization.value)
      await loadEnvironments()
    } catch (e) {
      if (e instanceof IdentityError && e.code === 'mfa_required' && e.details?.challenge) mfaChallenge.value = e.details.challenge
      else if ((e as Error).name !== 'AbortError') error.value = consoleError(e)
    } finally { pending.value = false }
  }
  async function loginPassword(email: string, password: string, org: string) {
    await completeLogin('/auth/login', { email: email.trim(), password, ...(org.trim() ? { organization_id: org.trim() } : {}) })
  }
  async function loginMfa(code: string) { await completeLogin('/auth/login/mfa', { challenge: mfaChallenge.value, code }) }
  async function switchOrganization(id: string) {
    if (id === organization.value) return
    const membership = identity.value?.organizations.find(item => item.id === id)
    if (!membership || (identity.value?.organization_locked && id !== identity.value.organization_id)) throw new Error('organization_not_accessible')
    resetScope(); organization.value = id
    if (identity.value) identity.value = { ...identity.value, organization_id: id, role: membership.role }
    if (demo.value) { identity.value = { ...demoIdentity, organization_id: id, role: id === 'demo-labs' ? 'viewer' : 'admin' } }
    else {
      identity.value = await api<Identity>('/v1/console/session')
      sessionStorage.setItem('joobqui.organization', id)
    }
    await loadEnvironments()
  }
  function switchEnvironment(id: string) {
    if (id && !environments.value.some(item => item.id === id)) return
    if (environment.value === id) return
    gate.reset(); lastFleet.value = null; fleetError.value = ''; environment.value = id
  }
  async function page(value: number) { gate.reset(); lastFleet.value = null; fleetError.value = '';  environment.value = ''; environments.value = []; offset.value = value; await loadEnvironments() }
  async function logout() {
    if (!demo.value) { try { await api('/v1/console/session', { method: 'DELETE' }) } catch (e) { if ((e as Error).message !== 'unauthenticated') { error.value = 'Sign out failed. Please try again.'; return false } } }
    resetScope(); identity.value = null; error.value = ''; sessionStorage.removeItem('joobqui.organization'); return true
  }
  return { mfaChallenge, capabilities, loginMfa, lastFleet, fleetError, environmentsLoading, identity, organization, environment, environments, demo, ready, error, pending, offset, nextOffset, api, initialize, login, loginPassword, logout, switchOrganization, switchEnvironment, page, loadEnvironments, generation: () => gate.generation }
}
