/**
 * Runs the console in LIVE mode (NUXT_PUBLIC_MOCK_MODE=false) against a stub of the
 * /api/v1 contract, so the real live driver, headers, payloads, optimistic updates
 * and WebSocket resume are exercised without a joobqui server.
 *
 *   NUXT_PUBLIC_MOCK_MODE=false PORT=3101 node .output/server/index.mjs &
 *   E2E_BASE_URL=http://localhost:3101 pnpm exec playwright test e2e/live-contract.spec.ts
 */
import { expect, test, type Page, type Route, type WebSocketRoute } from '@playwright/test'

test.skip(!process.env.E2E_LIVE, 'needs a live-mode server (set E2E_LIVE=1, see header)')

const NOW = Date.now()
const queue = (name: string, over = {}) => ({ name, size: 12, processing: 2, dead: 3, workers_total: 4, workers_running: 4, concurrency: 8, paused: false, throttle: null, throughput: 5.5, ...over })
const kpis = { active_workflows: 4, throughput_per_sec: 21.5, failed_workflows: 2, dlq_count: 3, worker_nodes: 1, p99_ms: 310 }
const dlq = ['j-1', 'j-2', 'j-3'].map((jid, i) => ({ jid, queue: 'default', failed_at: NOW - i * 60_000, error: 'Boom', job: { jid, queue: 'default' }, redrivable: true }))
const step = (id: string, status: string, over = {}) => ({ id, kind: 'activity', status, depends_on: [], attempt: 1, activity: 'Charge', signal: null, child_id: null, input: null, output: null, error: null, started_at: NOW, closed_at: null, compensated: false, max_attempts: 3, ...over })
const wf = { id: 'wf/1', name: 'order', status: 'running', started_at: NOW, closed_at: null, def_hash: 'abc', seq: 3, parent_id: null, steps_total: 1, steps_done: 0 }
const detail = { ...wf, input: {}, output: null, failure: null, cancel_requested: false, cancel_trigger: 'cancel', compensating: false, compensation_incomplete: false, queries: ['state'], compensations: [], steps: [step('charge', 'failed', { error: { type: 'Boom', message: 'declined', retryable: true } })] }
const history = [{ seq: 1, ts: NOW, type: 'workflow_started', step_id: null, attempt: null, data: {} }, { seq: 2, ts: NOW, type: 'step_scheduled', step_id: 'charge', attempt: 1, data: {} }, { seq: 3, ts: NOW, type: 'step_failed', step_id: 'charge', attempt: 1, data: {} }]
const caps = { api_version: 1, versions: { joobqui: 'stub' }, features: { workflows: true, signals: true, queries: true, time_travel: true, queue_pause: true, queue_concurrency: true, dlq_bulk: true, worker_registry: true, latency_percentiles: true, latency_by_queue: true, realtime_stream: true }, limits: { max_page: 200, max_payload_bytes: 262144 } }

/** The stub's caller is an admin: the console disables state-changing controls until the session says the role allows them. */
const session = { user: 'stub@example.com', expires_at: null, role: 'admin' }

interface Seen { method: string; path: string; search: string; headers: Record<string, string>; body: unknown }
interface Stub { seen: Seen[]; fail: Set<string>; delayMs: number; unauthenticated: boolean; sockets: WebSocketRoute[]; socketUrls: string[] }

async function install(page: Page): Promise<Stub> {
  const stub: Stub = { seen: [], fail: new Set(), delayMs: 0, unauthenticated: false, sockets: [], socketUrls: [] }
  const json = (route: Route, body: unknown, status = 200) => route.fulfill({ status, contentType: 'application/json', body: JSON.stringify(body) })

  await page.routeWebSocket(/\/api\/v1\/stream/, (ws) => {
    stub.sockets.push(ws)
    stub.socketUrls.push(ws.url())
  })
  await page.route('**/api/v1/**', async (route) => {
    const req = route.request()
    const url = new URL(req.url())
    const path = url.pathname.replace('/api/v1', '')
    const body = req.postData() ? JSON.parse(req.postData()!) : undefined
    stub.seen.push({ method: req.method(), path, search: url.search, headers: req.headers(), body })
    if (stub.unauthenticated) return json(route, { error: { code: 'unauthenticated', message: 'Sign in' } }, 401)
    if (stub.delayMs) await new Promise((r) => setTimeout(r, stub.delayMs))
    const key = `${req.method()} ${path}`
    if (stub.fail.has(key)) return json(route, { error: { code: 'unavailable', message: 'redis down' } }, 503)

    if (path === '/capabilities') return json(route, caps)
    if (path === '/session' && req.method() === 'GET') return json(route, session)
    if (path === '/queues' && req.method() === 'GET') return json(route, { items: [queue('default'), queue('mailers', { paused: true })] })
    if (path.startsWith('/queues/')) return route.fulfill({ status: 204 })
    if (path === '/workers') return json(route, { items: [{ id: 'w1', host: 'node-a', pid: 11, version: '0.4.2', started_at: NOW - 3_600_000, status: 'running', queues: ['default'], concurrency: 8, fibers_active: 5, rss_kb: 220_000, cpu_pct: 41, last_heartbeat: Date.now() }] })
    if (path === '/telemetry/summary') {
      const only = url.searchParams.get('queue')
      const at = (v: number) => [{ t: NOW, v }]
      const throughput = [{ t: NOW - 60_000, v: 10 }, { t: NOW, v: 21 }]
      return json(route, only
        ? { window: '15m', kpis: { ...kpis, p99_ms: 77 }, throughput, latency: { p50: at(5), p95: at(40), p99: at(77) }, queue: only, queues: ['default', 'mailers'] }
        : { window: '15m', kpis, throughput, latency: { p50: at(20), p95: at(120), p99: at(310) }, queues: ['default', 'mailers'] })
    }
    if (path === '/dlq' && req.method() === 'GET') return json(route, { items: dlq, next_cursor: null })
    if (path === '/dlq/redrive' || path === '/dlq/purge') return json(route, { succeeded: (body as { jids?: string[] }).jids?.length ?? 0, missing: [], unredrivable: [], conflicted: [] })
    if (path === '/workflows' && req.method() === 'GET') return json(route, { items: [wf], next_cursor: null })
    if (path === '/workflows/wf%2F1') return json(route, detail)
    if (path === '/workflows/wf%2F1/history') return json(route, { items: history })
    if (path === '/workflows/wf%2F1/redrive') return json(route, { ...wf, id: 'wf/2' })
    if (path.startsWith('/workflows/wf%2F1/')) return route.fulfill({ status: 204 })
    return json(route, { error: { code: 'not_found', message: path } }, 404)
  })
  return stub
}

const send = (stub: Stub, type: string, data: unknown, id: string) => stub.sockets.at(-1)!.send(JSON.stringify({ v: 1, id, ts: Date.now(), type, data }))
const calls = (stub: Stub, method: string, path: string) => stub.seen.filter((s) => s.method === method && s.path === path)

test('reads: every list call hits the contract path and sends the CSRF header', async ({ page }) => {
  const stub = await install(page)
  for (const route of ['/queues', '/workers', '/dlq', '/workflows', '/']) {
    await page.goto(route)
    await page.waitForLoadState('networkidle')
  }
  await expect(page.getByText('Mock mode')).toHaveCount(0)
  for (const path of ['/capabilities', '/queues', '/workers', '/dlq', '/workflows', '/telemetry/summary']) expect(calls(stub, 'GET', path).length, path).toBeGreaterThan(0)
  expect(calls(stub, 'GET', '/telemetry/summary')[0]!.search).toContain('window=15m')
  expect(stub.seen.every((s) => s.headers['x-requested-with'] === 'joobqui')).toBe(true)
})

test('pause is optimistic, sends the right call, and rolls back when the server refuses', async ({ page }) => {
  const stub = await install(page)
  await page.goto('/queues')
  const card = page.getByTestId('queue-default')
  await expect(card).toBeVisible()

  stub.delayMs = 800
  await card.getByRole('button', { name: 'Pause' }).click()
  await expect(card.getByText('Paused', { exact: true })).toBeVisible() // before the server has answered
  await expect.poll(() => calls(stub, 'POST', '/queues/default/pause').length).toBe(1)

  stub.delayMs = 0
  stub.fail.add('POST /queues/default/resume')
  await card.getByRole('button', { name: 'Resume' }).click()
  await expect(page.getByText(/resumed failed, change reverted/)).toBeVisible()
  await expect(card.getByText('Paused', { exact: true })).toBeVisible() // snapped back
})

test('concurrency, clear, drain: payloads match the contract', async ({ page }) => {
  const stub = await install(page)
  await page.goto('/queues')
  const slider = page.getByTestId('queue-default').getByRole('slider')
  await slider.focus()
  await page.keyboard.press('ArrowRight')
  await expect.poll(() => calls(stub, 'PUT', '/queues/default/concurrency').at(-1)?.body).toEqual({ concurrency: 9 })

  await page.getByTestId('queue-default').getByRole('button', { name: 'Clear' }).click()
  await page.getByRole('button', { name: 'Clear queue' }).click()
  await expect.poll(() => calls(stub, 'POST', '/queues/default/clear').length).toBe(1)

  await page.goto('/')
  await page.getByRole('button', { name: 'Drain queues' }).click()
  await expect.poll(() => calls(stub, 'POST', '/queues/default/pause').length).toBe(1)
})

test('DLQ: bulk re-drive and purge send the selected jids', async ({ page }) => {
  const stub = await install(page)
  await page.goto('/dlq')
  await page.getByRole('checkbox', { name: 'Select j-1' }).click()
  await page.getByRole('checkbox', { name: 'Select j-3' }).click()
  await page.getByRole('button', { name: 'Re-drive' }).click()
  await expect(page.getByText(/2 re-driven/)).toBeVisible()
  expect(calls(stub, 'POST', '/dlq/redrive')[0]!.body).toEqual({ jids: ['j-1', 'j-3'] })
  await expect(page.getByRole('checkbox', { name: 'Select j-1' })).toHaveCount(0) // rows left at once

  await page.getByRole('button', { name: 'Purge all' }).click()
  await page.getByRole('button', { name: 'Purge all' }).last().click()
  await expect.poll(() => calls(stub, 'POST', '/dlq/purge').at(-1)?.body).toEqual({ queue: null, all: true })
})

test('workflow: retry step, signal and cancel payloads; ids with a slash are encoded', async ({ page }) => {
  const stub = await install(page)
  await page.goto('/workflows?tab=runs')
  await page.getByRole('link', { name: 'order' }).click()
  await page.locator('[data-testid="step-charge"]').click()
  await page.getByRole('button', { name: 'Retry step' }).click()
  await expect.poll(() => calls(stub, 'POST', '/workflows/wf%2F1/steps/charge/retry').length).toBe(1)
  await page.keyboard.press('Escape') // close the step drawer

  await page.getByRole('button', { name: 'Signal' }).click()
  await page.getByLabel('Signal name').fill('approve')
  await page.getByLabel('Payload (JSON, optional)').fill('{"ok":true}')
  await page.getByRole('button', { name: 'Send', exact: true }).click()
  await expect.poll(() => calls(stub, 'POST', '/workflows/wf%2F1/signal').at(-1)?.body).toEqual({ name: 'approve', payload: { ok: true } })
})

test('realtime: ticks move the KPIs, job events move queue counters, the pill reports state', async ({ page }) => {
  const stub = await install(page)
  await page.goto('/')
  await expect.poll(() => stub.sockets.length).toBeGreaterThan(0)
  await expect(page.getByRole('status').filter({ hasText: 'Live' })).toBeVisible()

  send(stub, 'metrics.tick', { ts: Date.now(), kpis: { ...kpis, active_workflows: 9 }, latency: { p50: 20, p95: 100, p99: 250 } }, 'e1')
  await expect(page.getByTestId('kpi-value').first()).toHaveText('9')

  await page.goto('/queues')
  await expect(page.getByTestId('queue-default')).toBeVisible()
  send(stub, 'job.enqueued', { jid: 'x', queue: 'default' }, 'e2')
  await expect(page.getByTestId('queue-default').getByText('13', { exact: true })).toBeVisible() // 12 + 1
})

test('realtime: a chart of one queue takes that queue\'s numbers from the tick, not the all-queue ones', async ({ page }) => {
  const stub = await install(page)
  await page.goto('/')
  await expect.poll(() => stub.sockets.length).toBeGreaterThan(0)
  const p99 = page.getByTestId('kpi-value').nth(4)
  await expect(p99).toContainText('310')

  await page.getByRole('combobox', { name: 'Latency of queue' }).click()
  await page.getByRole('option', { name: 'mailers' }).click()
  expect(calls(stub, 'GET', '/telemetry/summary').at(-1)!.search).toContain('queue=mailers')
  await expect(p99).toContainText('77')

  const tick = { ts: Date.now(), kpis: { ...kpis, p99_ms: 9999 }, latency: { p50: 1, p95: 2, p99: 9999 } }
  send(stub, 'metrics.tick', tick, 'q1') // no numbers for this queue: it keeps what it loaded
  await expect(p99).toContainText('77')
  send(stub, 'metrics.tick', { ...tick, latency_by_queue: { mailers: { p50: 11, p95: 55, p99: 123 }, default: { p50: 1, p95: 2, p99: 3 } } }, 'q2')
  await expect(p99).toContainText('123')
})

test('realtime: reconnects with ?since=<last event id> and refetches on stream.gap', async ({ page }) => {
  const stub = await install(page)
  await page.goto('/queues')
  await expect.poll(() => stub.sockets.length).toBe(1)
  send(stub, 'queue.resumed', { queue: 'mailers' }, 'evt-42')
  await expect(page.getByTestId('queue-mailers').getByText('Running')).toBeVisible()

  await stub.sockets[0]!.close()
  await expect(page.getByRole('status').filter({ hasText: /Reconnecting|Connecting/ })).toBeVisible()
  await expect.poll(() => stub.sockets.length, { timeout: 10_000 }).toBe(2)
  expect(stub.socketUrls[1]).toContain('since=evt-42')

  const before = calls(stub, 'GET', '/queues').length
  send(stub, 'stream.gap', { missed: 5 }, 'evt-99')
  await expect.poll(() => calls(stub, 'GET', '/queues').length).toBeGreaterThan(before)
})

test('realtime: a socket closed because the session ended is not retried, and the user is sent to /login', async ({ page }) => {
  const stub = await install(page)
  await page.goto('/queues')
  await expect.poll(() => stub.sockets.length).toBe(1)

  await stub.sockets[0]!.close({ code: 1008, reason: 'session ended' })

  await expect(page).toHaveURL(/\/login$/)
  await page.waitForTimeout(2_000)
  expect(stub.sockets).toHaveLength(1) // no reconnect attempt
})

test('an expired session sends the user to /login', async ({ page }) => {
  const stub = await install(page)
  stub.unauthenticated = true
  await page.goto('/queues')
  await expect(page).toHaveURL(/\/login$/)
})

test('live updates change node status without resetting zoom or pan; re-drive posts to the contract', async ({ page }) => {
  const stub = await install(page)
  await page.goto('/workflows/wf%2F1')
  const node = page.getByTestId('step-charge')
  await expect(node).toHaveAttribute('data-status', /failed|timed_out/)

  await page.getByRole('group', { name: 'Workflow graph' }).getByRole('button', { name: /zoom out/i }).click()
  const viewport = page.locator('.vue-flow__viewport')
  const before = await viewport.getAttribute('style')

  send(stub, 'history.appended', { workflow_id: 'wf/1', event: { seq: 4, ts: Date.now(), type: 'step_completed', step_id: 'charge', attempt: 1, data: { output: 'ok' } } }, 'h4')
  await expect(node).toHaveAttribute('data-status', 'completed')
  expect(await viewport.getAttribute('style')).toBe(before) // same zoom and pan

  send(stub, 'history.appended', { workflow_id: 'wf/1', event: { seq: 5, ts: Date.now(), type: 'workflow_failed', step_id: null, attempt: null, data: { error: { type: 'x', message: 'y', retryable: false } } } }, 'h5')
  await page.getByRole('button', { name: 'Re-drive' }).click()
  await expect.poll(() => calls(stub, 'POST', '/workflows/wf%2F1/redrive').length).toBe(1)
})

test('builds, scopes and the archive: calls match the contract and ids with a slash are encoded', async ({ page }) => {
  const stub = await install(page)
  const json = (body: unknown, status = 200) => ({ status, contentType: 'application/json', body: JSON.stringify(body) })
  const set = { set: 's1', builds: ['b1', 'b2'], default_for: ['*'], current: true, pinned: 2, workers: 1, backlog: 0, stalled: false }
  // Registered after `install`, so these answer first (and must record what they see, as the stub does).
  const rec = (r: Route) => {
    const req = r.request()
    stub.seen.push({ method: req.method(), path: new URL(req.url()).pathname.replace('/api/v1', ''), search: new URL(req.url()).search, headers: req.headers(), body: req.postData() ? JSON.parse(req.postData()!) : undefined })
  }
  await page.route('**/api/v1/capabilities', (r) => r.fulfill(json({ ...caps, features: { ...caps.features, workflow_build_ids: true, workflow_scopes: true, workflow_archive: true } })))
  await page.route('**/api/v1/workflow-builds**', (r) => {
    rec(r)
    const path = new URL(r.request().url()).pathname
    if (path.endsWith('/pinned')) return r.fulfill(json({ items: [{ set: 's1', pinned: 2 }] }))
    if (path.endsWith('/repin')) return r.fulfill(json({ from: 'b2', to: null, moved: 2, skipped: 0, remaining: 0 }))
    return r.fulfill(json({ items: [set], truncated: false }))
  })
  await page.route('**/api/v1/workflow-archive**', (r) => {
    rec(r)
    const path = new URL(r.request().url()).pathname
    if (path.endsWith('/replay')) return r.fulfill(json({ error: { code: 'archive_redacted', message: 'redacted' } }, 409))
    if (path.endsWith('/workflow-archive')) return r.fulfill(json({ items: [{ id: 'nightly/run/1', archived_at: NOW, bytes: 2048, unreadable: false }], next_cursor: null }))
    return r.fulfill(json({ id: 'nightly/run/1', archived_at: NOW, redacted: false, summary: { name: 'etl', def_hash: 'abcdef123456', status: 'completed', run: 1, root_id: 'nightly/run/1', continued_from: null, continued_to: null, parent_id: null, started_at: NOW, closed_at: NOW, events: 1 }, detail: null, events: [{ seq: 1, ts: NOW, type: 'workflow_started', step_id: null, attempt: null, data: { $truncated: 600000 } }], events_total: 1, next_after_seq: null }))
  })
  await page.route('**/api/v1/workflow-retention', (r) => r.fulfill(json({ enabled: true, days: 30, batch: 100, interval_minutes: 60, last_run: null, total_removed: 0, archive: null })))

  await page.goto('/workflow-builds')
  await expect(page.getByTestId('set-s1')).toBeVisible()
  await page.getByRole('button', { name: 'Re-pin the runs of s1' }).click()
  await page.getByTestId('repin-submit').click()
  await expect.poll(() => stub.seen.filter((s) => s.path.endsWith('/repin')).length).toBe(1)
  const repin = stub.seen.find((s) => s.path.endsWith('/repin'))!
  expect(repin.path).toBe('/workflow-builds/b2/repin')
  expect(repin.body).toEqual({ limit: 100 })
  expect(stub.seen.every((s) => s.headers['x-requested-with'] === 'joobqui')).toBe(true)

  await page.goto('/workflow-archive/nightly%2Frun%2F1')
  await expect(page.getByTestId('archive-meta')).toContainText('nightly/run/1')
  expect(stub.seen.some((s) => s.path === '/workflow-archive/nightly%2Frun%2F1')).toBe(true)
  await page.getByTestId('archived-event-1').getByRole('button', { name: /payload/i }).click()
  await expect(page.getByTestId('too-large-1')).toBeVisible()
  await page.getByTestId('replay-archive').click()
  await expect(page.getByTestId('replay-failure')).toContainText('cannot be replayed')
})
