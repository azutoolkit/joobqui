import type { Http } from '~/services/api/http'
import { ApiError } from '~/types/api'

export interface OperationsScope { organization: string; environment: string; generation: number; selfHosted?: boolean }
export function operationsBase(scope: OperationsScope): string {
  if (scope.selfHosted) return ''
  return `/v1/environments/${encodeURIComponent(scope.environment)}/console`
}
export function operationsDownload(scope: OperationsScope, path: string): string {
  const url = new URL(`${operationsBase(scope)}${path}`, 'https://console.invalid')
  if (!scope.selfHosted) url.searchParams.set('organization_id', scope.organization)
  return url.pathname + url.search
}
/** Each driver is bound to one scope. Old async/bulk actions can never switch targets. */
export function operationsHttp(scope: OperationsScope, current: () => OperationsScope, signal: AbortSignal, fetcher: typeof fetch = fetch): Http {
  return async (method, path, options = {}) => {
    const valid = () => { const value = current(); return value.generation === scope.generation && value.organization === scope.organization && value.environment === scope.environment }
    if (!scope.environment || !valid()) throw new DOMException('Environment changed', 'AbortError')
    const url = new URL(`${operationsBase(scope)}${path}`, 'https://console.invalid')
    for (const [name, value] of Object.entries(options.query ?? {})) {
      if (value === null || value === undefined) continue
      for (const item of Array.isArray(value) ? value : [value]) url.searchParams.append(name, String(item))
    }
    const response = await fetcher(url.pathname + url.search, {
      method, credentials: 'same-origin', signal, headers: { 'X-Organization-ID': scope.organization, 'X-Requested-With': 'joobqui', 'Content-Type': 'application/json', Accept: 'application/json' },
      ...(options.body === undefined ? {} : { body: JSON.stringify(options.body) }),
    })
    const data = response.status === 204 ? undefined : await response.json()
    if (!valid()) throw new DOMException('Environment changed', 'AbortError')
    if (!response.ok) throw new ApiError(data?.error?.code ?? 'request_failed', data?.error?.message ?? data?.error?.code ?? 'Request failed', response.status)
    return data
  }
}
