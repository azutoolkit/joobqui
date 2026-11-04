import { describe, expect, it, vi } from 'vitest'
import { operationsHttp, operationsDownload } from '../console/utils/operationsClient'

describe('SaaS operational transport', () => {
  const initial = { organization: 'org-a', environment: 'env-a', generation: 1 }
  it('binds requests and repeated query values to the selected environment', async () => {
    const fetcher = vi.fn<typeof fetch>().mockResolvedValue(new Response('{"items":[]}'))
    const controller = new AbortController()
    const http = operationsHttp(initial, () => initial, controller.signal, fetcher)
    await http('GET', '/api/v1/workflows', { query: { status: ['running', 'failed'], offset: 0 } })
    expect(fetcher).toHaveBeenCalledWith('/v1/environments/env-a/console/api/v1/workflows?status=running&status=failed&offset=0', expect.objectContaining({ credentials: 'same-origin', signal: controller.signal, headers: expect.objectContaining({ 'X-Organization-ID': 'org-a' }) }))
  })
  it('rejects follow-up mutations from an old bulk action before sending them', async () => {
    const fetcher = vi.fn<typeof fetch>()
    const http = operationsHttp(initial, () => ({ ...initial, environment: 'env-b', generation: 2 }), new AbortController().signal, fetcher)
    await expect(http('POST', '/api/v1/workflows/run/cancel')).rejects.toMatchObject({ name: 'AbortError' })
    expect(fetcher).not.toHaveBeenCalled()
  })
  it('discards a response arriving after the organization changes', async () => {
    let current = initial
    let finish!: (value: Response) => void
    const fetcher = vi.fn<typeof fetch>().mockImplementation(() => new Promise(resolve => { finish = resolve }))
    const http = operationsHttp(initial, () => current, new AbortController().signal, fetcher)
    const request = http('GET', '/api/v1/queues')
    current = { ...initial, organization: 'org-b', generation: 2 }
    finish(new Response('{"items":["private"]}'))
    await expect(request).rejects.toMatchObject({ name: 'AbortError' })
  })
  it('preserves errors and never retries a mutation', async () => {
    const fetcher = vi.fn<typeof fetch>().mockResolvedValue(new Response('{"error":{"code":"forbidden_role"}}', { status: 403 }))
    const http = operationsHttp(initial, () => initial, new AbortController().signal, fetcher)
    await expect(http('POST', '/api/v1/queues/mail/pause')).rejects.toMatchObject({ message: 'forbidden_role', status: 403 })
    expect(fetcher).toHaveBeenCalledTimes(1)
  })
  it('adds the organization selector to downloads without any credentials', () => {
    expect(operationsDownload(initial, '/api/v1/export/dlq?format=json')).toBe('/v1/environments/env-a/console/api/v1/export/dlq?format=json&organization_id=org-a')
  })
  it('routes directly to /api/v1 when running in self-hosted mode', async () => {
    const selfHostedScope = { organization: 'self-hosted', environment: 'local', generation: 1, selfHosted: true }
    const fetcher = vi.fn<typeof fetch>().mockResolvedValue(new Response('{"items":[]}'))
    const controller = new AbortController()
    const http = operationsHttp(selfHostedScope, () => selfHostedScope, controller.signal, fetcher)
    await http('GET', '/api/v1/queues')
    expect(fetcher).toHaveBeenCalledWith('/api/v1/queues', expect.objectContaining({ credentials: 'same-origin' }))
    expect(operationsDownload(selfHostedScope, '/api/v1/stream')).toBe('/api/v1/stream')
  })
})
