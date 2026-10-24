import { ApiError, type ApiErrorBody } from '~/types/api'

export type HttpMethod = 'GET' | 'POST' | 'PUT' | 'DELETE'

export interface RequestOptions {
  /** An array repeats the parameter (`eq=a&eq=b`). */
  query?: Record<string, string | number | string[] | undefined | null>
  body?: unknown
}

export type Http = <T>(method: HttpMethod, path: string, options?: RequestOptions) => Promise<T>

interface FetchLikeError {
  status?: number
  statusCode?: number
  data?: unknown
  message?: string
}

/** Turns anything a failed request can throw into an ApiError with a stable `code`. */
export function toApiError(error: unknown): ApiError {
  if (error instanceof ApiError) return error
  const e = (error ?? {}) as FetchLikeError
  const status = e.status ?? e.statusCode ?? 0
  const body = e.data as Partial<ApiErrorBody> | undefined
  if (body?.error?.code) return new ApiError(body.error.code, body.error.message ?? body.error.code, status, body.error.details)
  if (status === 401) return new ApiError('unauthenticated', 'Please sign in.', 401)
  if (status === 0) return new ApiError('network', 'Could not reach the server.', 0)
  return new ApiError('http_error', e.message ?? `Request failed (${status})`, status)
}

/**
 * Builds the request function drivers use. The mutation header is the CSRF guard the
 * server requires (cookies are SameSite=Strict as well); bearer tokens may replace the cookie.
 */
export function createHttp(baseURL: string, token?: () => string | null | undefined): Http {
  return async <T>(method: HttpMethod, path: string, options: RequestOptions = {}): Promise<T> => {
    const bearer = token?.()
    try {
      return await $fetch<T>(path, {
        baseURL,
        method,
        query: options.query ? Object.fromEntries(Object.entries(options.query).filter(([, v]) => v !== undefined && v !== null && !(Array.isArray(v) && v.length === 0))) : undefined,
        body: options.body as Record<string, unknown> | undefined,
        credentials: 'include',
        responseType: 'json',
        retry: 0,
        headers: {
          Accept: 'application/json',
          'X-Requested-With': 'joobqui',
          ...(bearer ? { Authorization: `Bearer ${bearer}` } : {}),
        },
      })
    } catch (error) {
      throw toApiError(error)
    }
  }
}
