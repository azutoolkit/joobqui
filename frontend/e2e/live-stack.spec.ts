/**
 * End to end against the REAL stack: joobqui-selfhosted (serving the built console under /ui/), Redis, Postgres,
 * and a workflow worker. Nothing is faked. The browser signs in with a local admin account (E2E_USER, E2E_PASSWORD) and
 * the direct API calls use a bearer token whose SHA-256 hash is in JOOBQUI_API_TOKENS (E2E_TOKEN). Run with
 * `script/e2e` (see frontend/docs/e2e.md), which sets all of that up, or by hand:
 *
 *   E2E_STACK=1 E2E_BASE_URL=http://localhost:4000 E2E_USER=e2e@example.com E2E_PASSWORD=... \
 *   E2E_TOKEN=e2e-token E2E_REDIS_PORT=6390 pnpm exec playwright test e2e/live-stack.spec.ts --workers=1
 */
import { execFileSync } from 'node:child_process'
import { expect, test, type APIRequestContext, type Page } from '@playwright/test'

test.skip(!process.env.E2E_STACK, 'needs the real stack (set E2E_STACK=1, see header)')
test.describe.configure({ mode: 'serial' })

const BASE = process.env.E2E_BASE_URL ?? 'http://localhost:4000'
const USER = process.env.E2E_USER ?? 'e2e@example.com'
const PASSWORD = process.env.E2E_PASSWORD ?? ''
const TOKEN = process.env.E2E_TOKEN ?? 'e2e-token'
const REDIS_PORT = process.env.E2E_REDIS_PORT ?? '6379'
const ui = (path: string) => `/ui${path}`

const headers = { Authorization: `Bearer ${TOKEN}`, 'X-Requested-With': 'joobqui' }
const api = async <T = any>(request: APIRequestContext, path: string): Promise<T> => (await request.get(`${BASE}/api/v1${path}`, { headers })).json()
const redis = (...args: string[]) => execFileSync('redis-cli', ['-p', REDIS_PORT, ...args]).toString()

/** Opens the sign-in page and waits for the public capabilities it reads (they decide which links and buttons it shows). */
async function openSignIn(page: Page) {
  const capabilities = page.waitForResponse((response) => new URL(response.url()).pathname === '/api/v1/capabilities')
  await page.goto(ui('/login'))
  return (await capabilities).json()
}

/** Fills in and sends the console's own sign-in form. */
async function submitSignIn(page: Page, user: string, password: string) {
  await page.getByLabel('Username').fill(user)
  await page.getByLabel('Password', { exact: true }).fill(password)
  await page.getByRole('button', { name: 'Sign in', exact: true }).click()
}

/** Signs in with the local account script/e2e created, the way a person does, and waits for the overview. */
async function signIn(page: Page) {
  await page.goto(ui('/login'))
  await submitSignIn(page, USER, PASSWORD)
  await expect(page).toHaveURL(/\/ui\/?$/)
}

/** Opens a console page and waits until the session has been read: role-gated controls are final from then on. */
async function open(page: Page, path: string) {
  await page.goto(ui(path))
  await expect(page.getByTestId('role-badge')).toBeVisible()
}

async function startFromConsole(page: Page, name: string, input: unknown): Promise<string> {
  await open(page, '/workflows')
  await page.getByRole('button', { name: 'Start workflow' }).click()
  const dialog = page.getByRole('dialog')
  await dialog.getByLabel('Name').fill(name)
  await dialog.getByLabel('Input (JSON)').fill(JSON.stringify(input))
  await dialog.getByRole('button', { name: 'Start' }).click()
  await expect(page).toHaveURL(/\/ui\/workflows\/.+/)
  return decodeURIComponent(new URL(page.url()).pathname.split('/').pop()!)
}

const stepStatus = (page: Page, id: string) => page.getByTestId(`step-${id}`)

test.describe('real stack', () => {
  test('local sign-in: a wrong password is refused, the right one grants a live session', async ({ page, context, request }) => {
    const wrong = await request.post(`${BASE}/api/v1/session`, { headers: { 'X-Requested-With': 'joobqui' }, data: { user: USER, password: 'definitely-wrong' } })
    expect(wrong.status()).toBe(401)

    await openSignIn(page)
    await submitSignIn(page, USER, 'definitely-wrong')
    await expect(page.getByRole('alert').filter({ hasText: 'Invalid credentials' })).toBeVisible()
    await expect(page).toHaveURL(/\/ui\/login/)

    await submitSignIn(page, USER, PASSWORD)
    await expect(page).toHaveURL(/\/ui\/?$/) // the overview, not /security: an admin need not enrol a second factor here
    await expect(page.getByText(/Mock mode/)).toHaveCount(0)
    await expect(page.getByRole('status').filter({ hasText: 'Live' })).toBeVisible() // a real WebSocket is open
    const cookies = await context.cookies()
    expect(cookies.some((c) => c.httpOnly)).toBe(true) // the session cookie is not readable by scripts
  })

  test('an unauthenticated visit to a console page is sent to the sign-in page', async ({ browser }) => {
    const page = await (await browser.newContext()).newPage()
    await page.goto(ui('/queues'))
    await expect(page).toHaveURL(/\/ui\/login/)
  })

  test('the overview shows real numbers, including the worker node that is running', async ({ page, request }) => {
    await signIn(page)
    await expect(page.getByTestId('kpi-value').first()).toBeVisible()
    await expect(page.getByLabel(/Worker nodes/i).or(page.getByText('Worker nodes'))).toBeVisible()
    const workers = (await api(request, '/workers')).items
    expect(workers.length).toBeGreaterThan(0)

    await open(page, '/workers')
    await expect(page.getByText(workers[0].host).first()).toBeVisible() // the host is in the card title, its filter and a menu
  })

  test('telemetry: jobs the workers process show up in the throughput series', async ({ request }) => {
    await request.post(`${BASE}/api/v1/workflows`, { headers, data: { name: 'smoke-test', input: {} } })

    await expect
      .poll(async () => (await api(request, '/telemetry/summary?window=1m')).throughput.some((point: { v: number }) => point.v > 0), { timeout: 30_000 })
      .toBe(true)
  })

  test('latency: the run time of those jobs becomes percentiles, in milliseconds', async ({ request }) => {
    await request.post(`${BASE}/api/v1/workflows`, { headers, data: { name: 'smoke-test', input: {} } })

    // Workers publish their histogram every 5 s and the server samples it every 5 s.
    await expect
      .poll(async () => (await api(request, '/telemetry/summary?window=15m')).latency.p99.length, { timeout: 45_000 })
      .toBeGreaterThan(0)
    const { latency, kpis } = await api(request, '/telemetry/summary?window=15m')
    const p50 = latency.p50.at(-1).v
    const p99 = latency.p99.at(-1).v
    expect(p50).toBeGreaterThan(0)
    expect(p99).toBeGreaterThanOrEqual(p50)
    expect(p99).toBeLessThan(60_000) // milliseconds, not seconds or microseconds
    expect(kpis.p99_ms === null || kpis.p99_ms > 0).toBe(true)
  })

  test('latency by queue: one queue alone, the queues listed, and nothing for one that does not exist', async ({ page, request }) => {
    test.setTimeout(120_000)
    await request.post(`${BASE}/api/v1/workflows`, { headers, data: { name: 'smoke-test', input: {} } })
    // The queue that ran those jobs just now (the live tick only lists queues with a job in the last minute).
    const queueOf = async () => {
      const all = await api(request, '/telemetry/summary?window=1m')
      const own = await Promise.all((all.queues as string[]).map(async (queue) => ({ queue, reply: await api(request, `/telemetry/summary?window=1m&queue=${encodeURIComponent(queue)}`) })))
      return own.find(({ reply }) => reply.latency.p99.length > 0)
    }
    await expect.poll(async () => (await queueOf())?.queue, { timeout: 45_000 }).toBeTruthy()

    const all = await api(request, '/telemetry/summary?window=15m')
    expect(all.queue).toBeUndefined()
    expect(all.queues.length).toBeGreaterThan(0)
    const busy = (await queueOf())!
    expect(busy.reply.queue).toBe(busy.queue)
    expect(busy.reply.latency.p99.at(-1).v).toBeGreaterThan(0)
    expect(busy.reply.latency.p99.at(-1).v).toBeLessThan(60_000)

    // The live tick carries the same queue's newest numbers (workers publish every 5 s, the server ticks every 5 s).
    await signIn(page)
    await expect(page.getByRole('status').filter({ hasText: 'Live' })).toBeVisible() // signed in, and the stream works
    const live = await page.evaluate((queue) => new Promise<{ p99: number } | null>((resolve) => {
      const socket = new WebSocket(`${location.origin.replace(/^http/, 'ws')}/api/v1/stream`)
      const timer = setTimeout(() => resolve(null), 20_000)
      const finish = (value: { p99: number } | null) => { clearTimeout(timer); socket.close(); resolve(value) }
      socket.onerror = () => finish(null)
      socket.onclose = () => finish(null)
      socket.onmessage = (message) => {
        const event = JSON.parse(message.data)
        const own = event.type === 'metrics.tick' ? event.data.latency_by_queue?.[queue] : undefined
        if (own) finish(own)
      }
    }), busy.queue)
    expect(live, 'a tick with that queue\'s latency arrives').not.toBeNull()
    expect(live!.p99).toBeGreaterThan(0)
    expect(live!.p99).toBeLessThan(60_000)

    const none = await api(request, '/telemetry/summary?window=15m&queue=no-such-queue')
    expect(none.latency.p99).toEqual([])
    expect(none.kpis.p99_ms).toBeNull()
  })

  test('smoke-test: start it from the console and watch the engine finish it live', async ({ page, request }) => {
    await signIn(page)
    const id = await startFromConsole(page, 'smoke-test', { source: 'e2e' })

    await expect(page.getByRole('main').getByText('Completed', { exact: true }).first()).toBeVisible({ timeout: 30_000 })
    for (const step of ['hello', 'settle', 'done']) await expect(stepStatus(page, step)).toHaveAttribute('data-status', 'completed')

    // What the console derived from the live event stream must equal what the server says. The run's own completion
    // lands just after its last step's, so wait for it instead of reading the status once (joobqui#131).
    await expect.poll(async () => (await api(request, `/workflows/${id}`)).status, { timeout: 15_000 }).toBe('completed')
    const detail = await api(request, `/workflows/${id}`)
    expect(detail.steps.map((s: any) => s.status)).toEqual(['completed', 'completed', 'completed'])
    const history = (await api(request, `/workflows/${id}/history`)).items
    await page.getByRole('tab', { name: /History/ }).click()
    await expect(page.getByRole('tab', { name: /History/ })).toContainText(String(history.length))

    await page.getByRole('tab', { name: 'Timeline' }).click()
    await expect(page.locator('[data-testid^="bar-hello-"]').first()).toBeVisible()
  })

  test('order-fulfilment: retry after a payment failure, approval by signal, completion', async ({ page, request }) => {
    await signIn(page)
    const id = await startFromConsole(page, 'order-fulfilment', { order: 'A-1', amount: 120, fault: 'charge' })

    await expect(stepStatus(page, 'manager_approval')).toHaveAttribute('data-status', 'waiting', { timeout: 30_000 })
    const detail = await api(request, `/workflows/${id}`)
    const charge = detail.steps.find((s: any) => s.id === 'charge_card')
    expect(charge.status).toBe('completed')
    expect(charge.attempt).toBe(2) // the first attempt failed, the retry succeeded

    await page.keyboard.press('s') // hotkey opens the signal dialog
    await page.getByLabel('Signal name').fill('approve')
    await page.getByRole('button', { name: 'Send', exact: true }).click()

    await expect(page.getByRole('main').getByText('Completed', { exact: true }).first()).toBeVisible({ timeout: 45_000 })
    await expect(stepStatus(page, 'notify_customer')).toHaveAttribute('data-status', 'completed')
  })

  test('order-fulfilment: a failure undoes earlier steps, and the run can be re-driven', async ({ page, request }) => {
    await signIn(page)
    const id = await startFromConsole(page, 'order-fulfilment', { order: 'B-2', amount: 50, fault: 'pack' })
    await expect(stepStatus(page, 'manager_approval')).toHaveAttribute('data-status', 'waiting', { timeout: 30_000 })
    await request.post(`${BASE}/api/v1/workflows/${id}/signal`, { headers, data: { name: 'approve' } })

    // The failed step shows first; the run is only `failed` once its compensations have finished.
    await expect.poll(async () => (await api(request, `/workflows/${id}`)).status, { timeout: 60_000 }).toBe('failed')
    await expect(page.getByRole('main').getByText('Failed', { exact: true }).first()).toBeVisible()
    const detail = await api(request, `/workflows/${id}`)
    const undone = detail.compensations.map((c: any) => c.status)
    expect(undone.length).toBeGreaterThanOrEqual(2) // refund and release
    expect(undone.every((s: string) => s === 'completed')).toBe(true)

    await page.getByRole('button', { name: 'Re-drive' }).click()
    await expect(page).toHaveURL(new RegExp(`${id}-redrive$`)) // one re-drive per run, with a predictable id
    await expect(page.getByTestId('workflow-meta')).toBeVisible()
  })

  test('a big payload is announced trimmed, the stored history keeps it, and the open page shows it whole', async ({ page, request }) => {
    await signIn(page)
    const id = await startFromConsole(page, 'order-fulfilment', { order: 'D-4' })
    await expect(stepStatus(page, 'manager_approval')).toHaveAttribute('data-status', 'waiting', { timeout: 30_000 })

    const note = `${'n'.repeat(100_000)}END-OF-NOTE`
    const sent = await request.post(`${BASE}/api/v1/workflows/${id}/signal`, { headers, data: { name: 'approve', payload: { note } } })
    expect(sent.ok()).toBe(true)
    await expect(stepStatus(page, 'manager_approval')).toHaveAttribute('data-status', 'completed', { timeout: 45_000 })

    // What the engine announced is small: no stream entry carries the 100 KB.
    const recent = redis('xrevrange', 'joobq:v1:events', '+', '-', 'count', '200')
    expect(recent).toContain('$truncated')
    expect(recent.length).toBeLessThan(60_000) // untrimmed it would hold the 100 KB payload twice (signal and step output)
    // What it stored is whole.
    const stored = (await api(request, `/workflows/${id}/history`)).items.find((e: any) => e.type === 'step_completed' && e.step_id === 'manager_approval')
    expect(stored.data.output.note).toHaveLength(note.length)

    // The page that was open when it happened ends up with the whole payload, not the placeholder.
    await page.getByRole('tab', { name: /History/ }).click()
    const row = page.getByRole('row').filter({ hasText: 'manager_approval' }).filter({ hasText: 'Step Completed' })
    await row.getByRole('button', { name: /Show payload/ }).click()
    await expect(page.getByRole('main')).toContainText('END-OF-NOTE')
    await expect(row.getByText('trimmed')).toHaveCount(0)
  })

  test('timeout: a run that outlasts its limit says "timing out" while it undoes its steps, then ends timed out', async ({ page, request }) => {
    await signIn(page)
    const id = await startFromConsole(page, 'ledger-close', {})

    // The limit is 2 s and the reconciler checks deadlines every second; the run then stays open until the
    // reconcile activity (8 s) returns, so the badge is up for several seconds.
    await expect.poll(async () => (await api(request, `/workflows/${id}`)).cancel_trigger, { timeout: 15_000 }).toBe('timeout')
    await expect(page.getByText('timing out', { exact: true })).toBeVisible()
    await expect(page.getByText('cancelling', { exact: true })).toHaveCount(0)

    await expect(page.getByRole('main').getByText('Timed Out', { exact: true }).first()).toBeVisible({ timeout: 30_000 })
    await expect.poll(async () => (await api(request, `/workflows/${id}`)).status, { timeout: 15_000 }).toBe('timed_out')
    const detail = await api(request, `/workflows/${id}`)
    expect(detail.cancel_trigger).toBe('timeout')
    const history = (await api(request, `/workflows/${id}/history`)).items.map((e: any) => e.type)
    expect(history).toContain('workflow_cancel_requested')
    expect(history.at(-1)).toBe('workflow_timed_out')
    await expect(page.getByText('timing out', { exact: true })).toHaveCount(0)
  })

  test('terminate stops a run that is waiting for a signal', async ({ page, request }) => {
    await signIn(page)
    const id = await startFromConsole(page, 'order-fulfilment', { order: 'C-3' })
    await expect(stepStatus(page, 'manager_approval')).toHaveAttribute('data-status', 'waiting', { timeout: 30_000 })

    await page.getByRole('button', { name: 'Terminate' }).click()
    await page.getByRole('alertdialog').getByRole('button', { name: 'Terminate' }).click()

    await expect(page.getByRole('main').getByText('Terminated', { exact: true }).first()).toBeVisible()
    await expect.poll(async () => (await api(request, `/workflows/${id}`)).status, { timeout: 15_000 }).toBe('terminated')
  })

  test('queues: pausing from the console is stored for the workers, and resuming clears it', async ({ page, request }) => {
    await signIn(page)
    await open(page, '/queues')
    const card = page.getByTestId('queue-wf_activities')
    await expect(card).toBeVisible()

    await card.getByRole('button', { name: 'Pause' }).click()
    await expect(card.getByText('Paused', { exact: true })).toBeVisible()
    await expect.poll(async () => redis('EXISTS', 'joobq:v1:paused:wf_activities')).toContain('1')

    await card.getByRole('button', { name: 'Resume' }).click()
    await expect.poll(async () => redis('EXISTS', 'joobq:v1:paused:wf_activities')).toContain('0')
  })

  test('dead letters: bulk re-drive puts the jobs back on their queue exactly once', async ({ page, request }) => {
    const jids = ['dead-1', 'dead-2', 'dead-3']
    for (const jid of jids) {
      redis('ZADD', 'joobq:v1:dead_letter', String(Date.now()), JSON.stringify({ jid, queue: 'wf_activities_dead', error: { message: 'boom' }, max_retries: 3, status: 'dead', retries: 0 }))
    }
    await signIn(page)
    await open(page, '/dlq')
    for (const jid of jids) await page.getByRole('checkbox', { name: `Select ${jid}` }).click()
    await page.getByRole('button', { name: 'Re-drive' }).click()
    await expect(page.getByText(/3 re-driven/)).toBeVisible()

    expect(Number(redis('LLEN', 'joobq:v1:queue:wf_activities_dead').trim())).toBe(3)
    const left = (await api(request, '/dlq')).items.filter((e: any) => jids.includes(e.jid))
    expect(left).toHaveLength(0)
    redis('DEL', 'joobq:v1:queue:wf_activities_dead')
  })

  test('the old front doors lead to local sign-in, which offers no shared sign-in and no sign-up while it is closed', async ({ page }) => {
    await page.goto(`${BASE}/`)
    await expect(page).toHaveURL(/\/ui\/login$/)

    // The sign-in page is the local one: a password form, no "Sign in with ..." button or link (no single sign-on is
    // configured), and no sign-up link (JOOBQUI_SIGNUP=closed).
    const capabilities = await openSignIn(page)
    expect(capabilities.sign_up).toBe('closed')
    expect(capabilities.sso?.enabled ?? false).toBe(false)
    await expect(page.getByLabel('Password', { exact: true })).toBeVisible()
    await expect(page.getByText(/Sign in with|JoobQUI SaaS/i)).toHaveCount(0)
    await expect(page.getByRole('link', { name: 'Create an account' })).toHaveCount(0)

    // The old sign-up address leads to the console's sign-up page, which says it is closed and has no form.
    await page.goto(`${BASE}/accounts/new`)
    await expect(page).toHaveURL(/\/ui\/signup$/)
    await expect(page.getByRole('status').filter({ hasText: 'New accounts are made by an administrator' })).toBeVisible()
    await expect(page.getByLabel('Password', { exact: true })).toHaveCount(0)
  })

  test('a page left open is sent to sign-in when its session is signed out somewhere else', async ({ page, context, request }) => {
    await signIn(page)
    await expect(page.getByRole('status').filter({ hasText: 'Live' })).toBeVisible()
    const cookie = (await context.cookies()).map((c) => `${c.name}=${c.value}`).join('; ')

    const out = await request.delete(`${BASE}/api/v1/session`, { headers: { Cookie: cookie, 'X-Requested-With': 'joobqui' } })
    expect(out.status()).toBe(204)

    // the server ends the page's live connection at its next check, and the console goes to sign-in
    await expect(page).toHaveURL(/\/ui\/login/, { timeout: 15_000 })
  })

  test('signing out ends the session for good: a copied cookie stops working, and so does a stale page', async ({ page, context, request }) => {
    await signIn(page)
    await expect(page.getByRole('status').filter({ hasText: 'Live' })).toBeVisible()
    const copied = (await context.cookies()).map((c) => `${c.name}=${c.value}`).join('; ')
    const asCopied = () => request.get(`${BASE}/api/v1/queues`, { headers: { Cookie: copied } })
    expect((await asCopied()).status()).toBe(200) // the copy works while the session does

    await page.getByRole('button', { name: 'Sign out' }).click()
    await expect(page).toHaveURL(/\/ui\/login/)

    expect((await asCopied()).status()).toBe(401) // signing out is not just the browser forgetting its cookie

    await page.goto(ui('/queues'))
    await expect(page).toHaveURL(/\/ui\/login/)
    await context.clearCookies()
  })
})
