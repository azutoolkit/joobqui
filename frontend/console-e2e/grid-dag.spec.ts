import { expect, test, type Page } from '@playwright/test'
import AxeBuilder from '@axe-core/playwright'
const base = process.env.CONSOLE_E2E_PATH ?? '/ui/'
const envs = ['Production', 'Staging'].map((name, i) => ({ id: `env-${i}`, organization_id: 'org-a', slug: name.toLowerCase(), name, status: 'connected', credential_revision: 1, observation: {} }))
const queue = (id = 'mailers', status = 'active') => ({ id, name: id, status, waiting: 24, processing: 2, processed: 1042 })
const result = (items: Record<string, unknown>[]) => ({ items, total: items.length, next_offset: null, skipped: 0, queue: 'mailers', queues: ['mailers'], catalog_status: 'published', schedule_controls: true, observed_at: new Date().toISOString() })
async function setup(page: Page, role = 'operator') {
  await page.route('**/v1/console/session', route => route.fulfill({ json: { account_id: 7, organization_id: 'org-a', organization_locked: true, environment_id: null, role, organizations: [{ id: 'org-a', name: 'Northstar', slug: 'northstar', role }] } }))
  await page.route('**/v1/environments?*', route => route.fulfill({ json: { environments: envs, next_offset: null } }))
}

test('pause updates immediately, denies duplicate clicks and rolls back a definite refusal', async ({ page }) => {
  await setup(page)
  await page.route('**/v1/environments/*/queues?*', route => route.fulfill({ json: result([queue()]) }))
  let release!: () => void, entered!: () => void, calls = 0
  const held = new Promise<void>(done => { release = done }), started = new Promise<void>(done => { entered = done })
  await page.route('**/queues/mailers/pause', async route => { ++calls; entered(); await held; await route.fulfill({ status: 403, json: { error: { code: 'forbidden_role' } } }) })
  await page.goto(`${base}queues`)
  await page.getByRole('row', { name: 'mailers, active', exact: true }).hover()
  await page.getByRole('button', { name: 'Actions for mailers', exact: true }).click()
  await expect(page.getByRole('menu', { name: 'Row actions for mailers' })).toBeVisible()
  await page.getByRole('menuitem', { name: 'Inspect redacted JSON' }).click()
  await expect(page.getByLabel('JSON details')).toBeVisible()
  await page.getByRole('button', { name: 'Pause mailers', exact: true }).click()
  await started
  await expect(page.getByText('Pausing…', { exact: true })).toBeVisible()
  await expect(page.getByRole('button', { name: 'Resume mailers', exact: true })).toBeDisabled()
  release()
  await expect(page.getByRole('alert')).toContainText('read-only access')
  await expect(page.getByRole('row', { name: 'mailers, active', exact: true })).toBeVisible()
  await expect(page.getByRole('button', { name: 'Retry same request' })).toHaveCount(0)
  expect(calls).toBe(1)
})

test('a palette queue action keeps ambiguous failure distinct until an authoritative refresh', async ({ page }) => {
  await setup(page)
  let paused = false, calls = 0
  await page.route('**/v1/environments/*/queues?*', route => route.fulfill({ json: result([queue('mailers', paused ? 'paused' : 'active')]) }))
  await page.route('**/queues/mailers/pause', async route => { ++calls; paused = true; await route.fulfill({ status: 503, json: { error: { code: 'redis_outcome_unavailable' } } }) })
  await page.goto(`${base}queues`)
  await page.getByRole('row', { name: 'mailers, active', exact: true }).focus()
  await page.keyboard.press('Control+k')
  await page.getByRole('combobox', { name: 'Search commands' }).fill('Pause queue mailers')
  await expect(page.getByRole('option', { name: /Pause queue mailers/ })).toBeVisible()
  await page.keyboard.press('Enter')
  await expect(page.getByRole('alert')).toContainText('Outcome unconfirmed')
  await expect(page.getByText('Unconfirmed', { exact: true })).toBeVisible()
  await page.getByRole('button', { name: 'Refresh', exact: true }).click()
  await expect(page.getByRole('row', { name: 'mailers, paused', exact: true })).toBeVisible()
  await expect(page.getByRole('button', { name: 'Retry same request' })).toHaveCount(0)
  expect(calls).toBe(1)
})

test('redrive reconciliation reuses the original key and body even after the member disappears', async ({ page }) => {
  await setup(page)
  const row = { id: 'dead-job', queue: 'mailers', status: 'dead', position: 0, revision: 'a'.repeat(40), retries: 0, payload: { message: 'retry me' } }
  let admitted = false, release!: () => void, entered!: () => void
  const held = new Promise<void>(done => { release = done }), started = new Promise<void>(done => { entered = done })
  const calls: { key: string; body: unknown }[] = []
  await page.route('**/v1/environments/*/dlq?*', route => route.fulfill({ json: result(admitted ? [] : [row]) }))
  await page.route('**/dlq/dead-job/redrive', async route => { calls.push({ key: route.request().headers()['idempotency-key']!, body: route.request().postDataJSON() }); admitted = true; if (calls.length === 1) { entered(); await held; await route.fulfill({ status: 503, json: { error: { code: 'control_plane_unavailable' } } }) } else await route.fulfill({ status: 202, json: { job_id: row.id } }) })
  await page.goto(`${base}dlq`)
  await page.getByRole('row', { name: 'dead-job, dead', exact: true }).hover()
  await page.getByRole('button', { name: 'Redrive job dead-job', exact: true }).click()
  await started
  await expect(page.getByRole('row', { name: 'dead-job, dead', exact: true })).toHaveCount(0)
  await expect(page.getByRole('heading', { name: 'Operation awaiting confirmation' })).toBeVisible()
  release()
  await expect(page.getByRole('alert')).toContainText('Outcome unconfirmed')
  await page.getByRole('button', { name: 'Refresh', exact: true }).click()
  await expect(page.getByRole('heading', { name: 'No jobs in Dead Letter Queue' })).toBeVisible()
  await expect(page.getByRole('button', { name: 'Retry same request' })).toBeVisible()
  await page.getByRole('button', { name: 'Retry same request' }).click()
  await expect(page.getByRole('status').filter({ hasText: 'returned to its queue' })).toBeVisible()
  expect(calls).toHaveLength(2); expect(calls[0]).toEqual(calls[1])
})

test('late action acknowledgements never overwrite the next environment', async ({ page }) => {
  await setup(page)
  await page.route('**/v1/environments/*/queues?*', route => route.fulfill({ json: result([queue(route.request().url().includes('/env-0/') ? 'mailers' : 'staging-q')]) }))
  let release!: () => void, entered!: () => void
  const held = new Promise<void>(done => { release = done }), started = new Promise<void>(done => { entered = done })
  await page.route('**/queues/mailers/pause', async route => { entered(); await held; await route.fulfill({ json: {} }).catch(() => {}) })
  await page.goto(`${base}queues`)
  await page.getByRole('row', { name: 'mailers, active', exact: true }).hover()
  await page.getByRole('button', { name: 'Pause mailers', exact: true }).click(); await started
  await page.getByLabel('Environment', { exact: true }).selectOption('env-1')
  await expect(page.getByRole('row', { name: 'staging-q, active', exact: true })).toBeVisible()
  release()
  await expect(page.getByText('mailers', { exact: true })).toHaveCount(0)
  await expect(page.getByRole('status').filter({ hasText: 'mailers paused' })).toHaveCount(0)
})

test('rows navigate by keyboard, payloads copy as text, and Spotlight searches the loaded Jobs page', async ({ page }) => {
  await setup(page, 'viewer')
  await page.addInitScript(() => { Object.defineProperty(navigator, 'clipboard', { configurable: true, value: { writeText: async (value: string) => { (window as unknown as { copied: string }).copied = value } } }) })
  await page.route('**/v1/environments/*/jobs?*', route => route.fulfill({ json: result(['job-a', 'job-b', 'job-c'].map(id => ({ id, queue: 'mailers', status: 'waiting', payload: { html: '<script>alert(1)</script>', password: '[REDACTED]' } }))) }))
  await page.goto(`${base}jobs`)
  await page.getByRole('row', { name: 'job-a, waiting', exact: true }).focus()
  await page.keyboard.press('ArrowDown')
  await expect(page.getByRole('row', { name: 'job-b, waiting', exact: true })).toBeFocused()
  await page.keyboard.press('ArrowRight')
  await expect(page.getByLabel('JSON details')).toContainText('<script>alert(1)</script>')
  expect(await page.locator('pre script').count()).toBe(0)
  await page.getByRole('button', { name: 'Copy JSON', exact: true }).click()
  await expect(page.getByRole('button', { name: 'JSON copied', exact: true })).toBeVisible()
  const copied = await page.evaluate(() => (window as unknown as { copied: string }).copied)
  expect(JSON.parse(copied)).toEqual({ html: '<script>alert(1)</script>', password: '[REDACTED]' })
  await page.getByRole('row', { name: 'job-b, waiting', exact: true }).focus(); await page.keyboard.press('ArrowLeft')
  await expect(page.getByLabel('JSON details')).toHaveCount(0)
  await page.keyboard.press('Control+k'); await page.getByRole('combobox', { name: 'Search commands' }).fill('jobs job-c'); await page.keyboard.press('Enter')
  await expect(page.getByLabel('Filter visible records')).toHaveValue('job-c')
  await expect(page.locator('.operation-row')).toHaveCount(1)
  await expect(page.getByRole('row', { name: 'job-c, waiting', exact: true })).toBeVisible()
  expect((await new AxeBuilder({ page }).withTags(['wcag2a', 'wcag2aa', 'wcag21aa']).analyze()).violations).toEqual([])
})

test('clipboard refusal preserves selectable JSON and gives an actionable error', async ({ page }) => {
  await setup(page, 'viewer')
  await page.addInitScript(() => { Object.defineProperty(navigator, 'clipboard', { configurable: true, value: { writeText: async () => { throw new Error('denied') } } }) })
  await page.route('**/v1/environments/*/jobs?*', route => route.fulfill({ json: result([{ id: 'job-a', queue: 'mailers', status: 'waiting', payload: { safe: true } }]) }))
  await page.goto(`${base}jobs`); await page.getByRole('button', { name: 'Inspect job-a', exact: true }).click(); await page.getByRole('button', { name: 'Copy JSON', exact: true }).click()
  await expect(page.getByRole('alert')).toContainText('Select the JSON and copy it manually')
  await expect(page.getByLabel('JSON details')).toContainText('true')
})

test('viewer selection never registers mutation commands or quick actions', async ({ page }) => {
  await setup(page, 'viewer')
  await page.route('**/v1/environments/*/queues?*', route => route.fulfill({ json: result([queue()]) }))
  await page.goto(`${base}queues`); await page.getByRole('row', { name: 'mailers, active', exact: true }).focus()
  await expect(page.getByRole('button', { name: 'Pause mailers', exact: true })).toHaveCount(0)
  await page.keyboard.press('Control+k'); await page.getByRole('combobox', { name: 'Search commands' }).fill('Pause queue')
  await expect(page.getByText('No matching commands', { exact: true })).toBeVisible()
})

test('hardware DAG cards use Bézier edges, accessible inspection, scoped selection and reduced-motion support', async ({ page }) => {
  await page.goto(`${base}workflows?demo=1`)
  await expect(page.locator('.workflow-hardware-node')).toHaveCount(7)
  expect(await page.locator('.vue-flow__edge-path').first().getAttribute('d')).toMatch(/[Cc]/)
  expect(await page.locator('.vue-flow__edge.animated').count()).toBeGreaterThan(0)
  await page.getByRole('button', { name: 'Inspect Await approval', exact: true }).click()
  await expect(page.locator('aside').last()).toContainText('Waiting for signal')
  await page.getByRole('button', { name: 'Zoom in', exact: true }).click(); await page.getByRole('button', { name: 'Fit graph to view', exact: true }).click()
  await expect(page.locator('.vue-flow__minimap')).toBeVisible()
  await page.getByText('Accessible step details', { exact: false }).click()
  await page.locator('button[data-step]').first().focus(); await page.keyboard.press('ArrowRight')
  await expect(page.locator('button[data-step]').nth(1)).toBeFocused()
  await page.keyboard.press('Enter'); await expect(page.locator('aside').last()).toContainText('Reserve inventory')
  expect((await new AxeBuilder({ page }).withTags(['wcag2a', 'wcag2aa', 'wcag21aa']).analyze()).violations).toEqual([])
  await page.getByRole('button', { name: 'Toggle theme', exact: true }).click()
  expect((await new AxeBuilder({ page }).withTags(['wcag2a', 'wcag2aa', 'wcag21aa']).analyze()).violations).toEqual([])
  await page.getByLabel('Environment', { exact: true }).selectOption('demo-acme-1')
  await expect(page.locator('aside').last()).toContainText('Select a hardware card')
  await expect(page.locator('aside').last()).not.toContainText('Reserve inventory')
  await page.emulateMedia({ reducedMotion: 'reduce' })
  expect(await page.locator('.vue-flow__edge.animated path').first().evaluate(el => getComputedStyle(el).animationName)).toBe('none')
})

test('live workflow metadata never silently substitutes a synthetic dependency graph', async ({ page }) => {
  await setup(page, 'viewer')
  await page.route('**/v1/environments/*/workflows?*', route => route.fulfill({ json: result([{ id: 'live-run', name: 'Customer workflow', status: 'running', seq: '12' }]) }))
  await page.route('**/v1/environments/*/workflow-graph?*', route => route.fulfill({ json: result([{ id: 'live-run', status: 'running', publication_status: 'unpublished' }]) }))
  await page.goto(`${base}workflows`)
  await expect(page.getByText('live-run', { exact: true })).toBeVisible()
  await page.getByRole('button', { name: 'Dependency explorer', exact: true }).click()
  await expect(page.getByRole('heading', { name: 'No published dependency graph' })).toBeVisible()
  await expect(page.locator('.workflow-hardware-node')).toHaveCount(0)
  await expect(page.getByRole('note')).toHaveCount(0)
  await expect(page.getByRole('button', { name: 'Explore workflow demo' })).toBeVisible()
})

test('live dependency observations poll, retain stale evidence, page history and clear across environments', async ({ page }) => {
  await setup(page, 'viewer')
  const run = { id: 'customer-run', name: 'Customer workflow', status: 'running', seq: '28' }
  await page.route('**/v1/environments/*/workflows?*', route => {
    const query = new URL(route.request().url()).searchParams
    const offset = Number(query.get('offset') ?? 0)
    return route.fulfill({ json: result([{ ...run, ...(query.has('id') ? { history: [{ type: offset ? 'StepCompleted' : 'WorkflowStarted', data: { safe: 'customer-history' } }], history_total: 28 } : {}) }]) })
  })
  let failed = false
  await page.route('**/v1/environments/*/workflow-graph?*', route => failed ? route.fulfill({ status: 503, json: { error: { code: 'operations_unavailable' } } }) : route.fulfill({ json: result([{ ...run, publication_status: 'current', observed_at: new Date().toISOString(), definition_hash: 'pinned-hash', description: 'Customer definition', nodes: [{ id: 'send', label: 'send', kind: 'Activity', status: 'completed', duration: '31 ms', x: 0, y: 0, dependsOn: [] }, { id: 'approve', label: 'approve', kind: 'Signal', status: 'waiting', duration: 'In progress', x: 280, y: 0, dependsOn: ['send'] }] }]) }))
  await page.goto(`${base}workflows`)
  await page.getByRole('button', { name: 'Dependency explorer', exact: true }).click()
  await expect(page.locator('.workflow-hardware-node')).toHaveCount(2)
  await expect(page.getByText('Current worker observation', { exact: true })).toBeVisible()
  await expect(page.getByRole('note')).toHaveCount(0)
  await page.getByRole('button', { name: 'Inspect approve', exact: true }).click()
  await expect(page.locator('aside').last()).toContainText('waiting')
  await expect(page.getByRole('region', { name: 'Execution history' })).toContainText('WorkflowStarted')
  await page.getByRole('button', { name: 'Next events', exact: true }).click()
  await expect(page.getByRole('region', { name: 'Execution history' })).toContainText('StepCompleted')
  failed = true
  await page.getByRole('button', { name: 'Refresh workflow', exact: true }).click()
  await expect(page.getByText('Stale or unverified observation', { exact: true })).toBeVisible()
  await expect(page.locator('.workflow-hardware-node')).toHaveCount(2)
  await page.getByLabel('Environment', { exact: true }).selectOption('env-1')
  await expect(page.locator('.workflow-hardware-node')).toHaveCount(0)
  await expect(page.locator('aside').last()).not.toContainText('approve')
})
