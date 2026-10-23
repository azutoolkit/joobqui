import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { createHttp } from '~/services/api/http'

describe('createHttp', () => {
  const fetchStub = vi.fn()
  beforeEach(() => {
    fetchStub.mockReset().mockResolvedValue({})
    vi.stubGlobal('$fetch', fetchStub)
  })
  afterEach(() => vi.unstubAllGlobals())
  const lastCall = () => fetchStub.mock.calls[fetchStub.mock.calls.length - 1] as [string, Record<string, unknown>]

  it('repeats an array parameter (eq=a&eq=b) and drops empty ones and undefined', async () => {
    await createHttp('')('GET', '/api/v1/workflows', { query: { eq: ['customer:acme', 'urgent:true'], range: [], prefix: undefined, status: 'running', limit: 10 } })
    const [path, options] = lastCall()
    expect(path).toBe('/api/v1/workflows')
    expect(options.query).toEqual({ eq: ['customer:acme', 'urgent:true'], status: 'running', limit: 10 })
  })

  it('sends the CSRF header and the cookie on every call, a bearer token only when there is one', async () => {
    await createHttp('')('POST', '/api/v1/workflows/a/replay')
    expect(lastCall()[1]).toMatchObject({ method: 'POST', credentials: 'include', headers: { 'X-Requested-With': 'joobqui', Accept: 'application/json' } })
    expect((lastCall()[1].headers as Record<string, string>).Authorization).toBeUndefined()
    await createHttp('', () => 'tok')('DELETE', '/api/v1/workflow-schedules/s')
    expect(lastCall()[1].headers).toMatchObject({ Authorization: 'Bearer tok', 'X-Requested-With': 'joobqui' })
  })

  it('turns a failed call into an ApiError with the server’s code, message and status', async () => {
    fetchStub.mockRejectedValue({ status: 422, data: { error: { code: 'invalid', message: 'attribute "x" is not registered' } } })
    await expect(createHttp('')('GET', '/api/v1/workflows')).rejects.toMatchObject({ code: 'invalid', status: 422, message: 'attribute "x" is not registered' })
  })
})
