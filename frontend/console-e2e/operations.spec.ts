import { expect, test } from '@playwright/test'
import AxeBuilder from '@axe-core/playwright'
const base = process.env.CONSOLE_E2E_PATH ?? '/ui/'
const environments = ['Production', 'Staging'].map((name, i) => ({ id: `env-${i}`, organization_id: 'org-a', slug: name.toLowerCase(), name, status: 'connected', credential_revision: 1, observation: {} }))
const identity = (role: string) => ({ account_id: 7, organization_id: 'org-a', organization_locked: true, environment_id: null, role, organizations: [{ id: 'org-a', slug: 'a', name: 'Northstar Labs', role }] })
const sample = (id: string) => ({ items: [{ id, queue: 'mailers', status: 'waiting', retries: 3, payload: { customer: 'cus_1042', message: '<script>alert(1)</script>' } }], total: 1, skipped: 0, next_offset: null, queues: ['mailers'], queue: 'mailers', observed_at: new Date().toISOString(), catalog_status: 'published', schedule_controls: true })
async function setup(page: import('@playwright/test').Page, role = 'viewer') {
  await page.route('**/v1/console/session', route => route.fulfill({ json: identity(role) }))
  await page.route('**/v1/environments?*', route => route.fulfill({ json: { environments, next_offset: null } }))
}
test('all operational menus are visible to a tenant viewer; job payload is safely inspectable', async ({ page }) => {
  await setup(page)
  await page.route('**/v1/environments/*/jobs?*', route => route.fulfill({ json: sample('tenant-job-1042') }))
  await page.goto(`${base}jobs`)
  for (const label of ['Jobs', 'Queues', 'Dead letters', 'Workers', 'Workflows', 'Schedules']) await expect(page.getByRole('link', { name: label, exact: true })).toBeVisible()
  for (const label of ['Worker builds', 'Workflow archive', 'Alerts', 'Workflow schedules', 'Access', 'Audit', 'Security', 'Settings']) {
    const entry = page.getByRole('link', { name: label, exact: true })
    await expect(entry).toBeVisible()
    await expect(entry).toHaveAttribute('href', /.+/)
  }
  await expect(page.getByText('tenant-job-1042', { exact: true })).toBeVisible()
  await expect(page.getByText('Read-only access', { exact: true })).toBeVisible()
  await expect(page.getByText('Enqueue a registered job', { exact: true })).toHaveCount(0)
  await page.getByRole('button', { name: 'Inspect tenant-job-1042', exact: true }).click()
  await expect(page.getByLabel('JSON details')).toContainText('<script>alert(1)</script>')
  expect(await page.locator('pre script').count()).toBe(0)
  expect((await new AxeBuilder({ page }).withTags(['wcag2a', 'wcag2aa', 'wcag21aa']).analyze()).violations).toEqual([])
  await page.setViewportSize({ width: 390, height: 844 })
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1)).toBe(true)
})
test('operator submits a job using a stable idempotency key across a failed retry', async ({ page }) => {
  await setup(page, 'operator')
  await page.route('**/v1/environments/*/jobs?*', route => route.fulfill({ json: sample('existing-job') }))
  const keys: string[] = []
  await page.route('**/v1/environments/*/jobs', async route => {
    keys.push(route.request().headers()['idempotency-key']!)
    await route.fulfill(keys.length === 1 ? { status: 503, json: { error: { code: 'redis_outcome_unavailable' } } } : { status: 202, json: { job_id: 'new-job-042' } })
  })
  await page.goto(`${base}jobs`)
  await page.getByText('Enqueue a registered job', { exact: true }).click()
  await page.getByLabel('Published job type').fill('MailJob')
  await page.getByLabel('Registered queue').fill('mailers')
  await page.getByLabel('JSON payload', { exact: true }).fill('{"message":"hello"}')
  await page.getByRole('button', { name: 'Enqueue job', exact: true }).click()
  await expect(page.getByRole('alert')).toBeVisible()
  await page.getByRole('button', { name: 'Enqueue job', exact: true }).click()
  await expect(page.getByRole('status').filter({ hasText: 'Job admitted' })).toContainText('new-job-042')
  expect(keys.length).toBe(2); expect(keys[0]).toBe(keys[1])
})
test('operations discard late results and expanded payloads when environment changes', async ({ page }) => {
  await setup(page)
  let release!: () => void, started!: () => void
  const waiting = new Promise<void>(done => { release = done }), entered = new Promise<void>(done => { started = done })
  await page.route('**/v1/environments/*/jobs?*', async route => {
    if (route.request().url().includes('/env-0/')) { started(); await waiting; await route.fulfill({ json: sample('production-private-job') }).catch(() => {}); return }
    await route.fulfill({ json: sample('staging-job') })
  })
  await page.goto(`${base}jobs`); await entered
  await page.getByLabel('Environment', { exact: true }).selectOption('env-1')
  await expect(page.getByText('staging-job', { exact: true })).toBeVisible()
  release()
  await expect(page.getByText('production-private-job', { exact: true })).toHaveCount(0)
  await page.getByRole('button', { name: 'Inspect staging-job', exact: true }).click()
  await expect(page.getByLabel('JSON details')).toBeVisible()
  await page.getByLabel('Environment', { exact: true }).selectOption('')
  await expect(page.getByLabel('JSON details')).toHaveCount(0)
})
