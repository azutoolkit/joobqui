import { expect, test, type Page } from '@playwright/test'
import AxeBuilder from '@axe-core/playwright'
const base = process.env.CONSOLE_E2E_PATH ?? '/ui/'
const environments = [{ id: 'env-a', organization_id: 'org-a', slug: 'production', name: 'Production', status: 'connected', credential_revision: 1, observation: {} }]
async function setup(page: Page, role = 'admin') {
  await page.route('**/v1/console/session', route => route.fulfill({ json: { account_id: 7, organization_id: 'org-a', organization_locked: true, environment_id: null, role, organizations: [{ id: 'org-a', name: 'Northstar Labs', slug: 'northstar', role }] } }))
  await page.route('**/v1/environments?*', route => route.fulfill({ json: { environments, next_offset: null } }))
  await page.route('**/v1/tenant/*?*', route => {
    const resource = new URL(route.request().url()).pathname.split('/').pop()
    const observed_at = new Date().toISOString()
    const items = resource === 'access' ? [{ id: '7', email: 'admin@example.test', name: 'Admin', role: 'admin', active: true }, { id: '8', email: 'viewer@example.test', name: 'Viewer', role: 'viewer', active: true }] : resource === 'audit' ? [{ id: '42', actor: 'account:7', action: 'settings.save', outcome: 'success', created_at: observed_at }] : resource === 'alerts' ? [{ id: 'rule-a', revision: 1, definition: { name: 'DLQ pressure', metric: 'dead', threshold: 10, enabled: true }, observation: { status: 'healthy', value: 0 }, observed_at }] : []
    return route.fulfill({ json: { observed_at, items, next_offset: null, ...(resource === 'settings' ? { organization: { id: 'org-a', slug: 'northstar', name: 'Northstar Labs', revision: 2 }, environments: [{ ...environments[0], revision: 1 }] } : {}) } })
  })
  await page.route('**/v1/environments/*/workflow-*?*', route => {
    const resource = new URL(route.request().url()).pathname.split('/').pop()
    return route.fulfill({ json: { items: [{ id: 'record-42', name: 'Order processing', status: 'active', workers: 3, pinned: 12, backlog: 2, events: 24, timezone: 'UTC', expression: '0 2 * * *' }], total: 1, next_offset: null, skipped: 0, queues: [], queue: '', catalog_status: 'published', schedule_controls: false, observed_at: new Date().toISOString(), resource } })
  })
}
test('all eight tenant destinations render accessible live pages with no pending navigation', async ({ page }) => {
  await setup(page)
  for (const [path, heading] of [['workflow-builds', 'Worker builds'], ['workflow-archive', 'Workflow archive'], ['workflow-schedules', 'Workflow schedules'], ['alerts', 'Alerts'], ['access', 'Access'], ['audit', 'Audit'], ['security', 'Security'], ['settings', 'Settings']]) {
    await page.goto(`${base}${path}`)
    await expect(page.getByRole('heading', { name: heading!, exact: true })).toBeVisible()
    await expect(page.getByText('Pending', { exact: true })).toHaveCount(0)
    if (path!.startsWith('workflow-')) await expect(page.getByRole('button', { name: 'Inspect record-42' })).toBeVisible()
    else if (path === 'settings') await expect(page.getByLabel('Organization display name')).toHaveValue('Northstar Labs')
    else if (path === 'access') await expect(page.getByText('viewer@example.test', { exact: true })).toBeVisible()
    expect((await new AxeBuilder({ page }).withTags(['wcag2a', 'wcag2aa', 'wcag21aa']).analyze()).violations).toEqual([])
  }
})
test('viewer sees explicit access boundaries and cannot issue tokens or mutate settings', async ({ page }) => {
  await setup(page, 'viewer')
  let privilegedReads = 0
  await page.route('**/v1/tenant/access?*', route => { ++privilegedReads; return route.abort() })
  await page.goto(`${base}access`)
  await expect(page.getByRole('heading', { name: 'Administrator access required' })).toBeVisible()
  expect(privilegedReads).toBe(0)
  await page.goto(`${base}security`)
  await expect(page.getByRole('button', { name: 'Issue 30-day token' })).toHaveCount(0)
  await page.goto(`${base}settings`)
  await expect(page.getByLabel('Organization display name')).toBeDisabled()
  await expect(page.getByRole('button', { name: 'Save organization', exact: true })).toHaveCount(0)
})
test('settings carries revisions and preserves the previous view on a conflict', async ({ page }) => {
  await setup(page)
  let submitted: unknown
  await page.route('**/v1/tenant/settings', async route => { submitted = route.request().postDataJSON(); await route.fulfill({ status: 409, json: { error: { code: 'settings_changed' } } }) })
  await page.goto(`${base}settings`)
  await page.getByLabel('Organization display name').fill('Renamed workspace')
  await page.getByRole('button', { name: 'Save organization', exact: true }).click()
  await expect(page.getByRole('alert')).toContainText('This record changed')
  expect(submitted).toEqual({ name: 'Renamed workspace', revision: 2 })
  await expect(page.getByLabel('Organization display name')).toHaveValue('Renamed workspace')
})
test('automation credentials are shown once and cleared when leaving the page', async ({ page }) => {
  await setup(page)
  await page.route('**/v1/tenant/security/tokens', route => route.fulfill({ json: { token: 'one-time-credential-fixture', id: 'token-a' } }))
  await page.goto(`${base}security`)
  await page.getByRole('button', { name: 'Issue 30-day token', exact: true }).click()
  await expect(page.getByLabel('Automation token · shown once')).toHaveValue('one-time-credential-fixture')
  expect(await page.evaluate(() => JSON.stringify(localStorage) + JSON.stringify(sessionStorage))).not.toContain('one-time-credential-fixture')
  await page.getByRole('link', { name: 'Settings', exact: true }).click()
  await page.getByRole('link', { name: 'Security', exact: true }).click()
  await expect(page.getByRole('heading', { name: 'Security', exact: true })).toBeVisible()
  await expect(page.getByLabel('Automation token · shown once')).toHaveCount(0)
})
test('operators create environment-scoped alert rules without administration controls', async ({ page }) => {
  await setup(page, 'operator')
  let submitted: Record<string, unknown> | undefined
  await page.route('**/v1/tenant/alerts/*', async route => { submitted = route.request().postDataJSON(); await route.fulfill({ json: {} }) })
  await page.goto(`${base}alerts`)
  await page.getByLabel('Rule name', { exact: true }).fill('DLQ warning')
  await page.getByLabel('Fire at or above').fill('25')
  await page.getByRole('button', { name: 'Create threshold rule', exact: true }).click()
  await expect(page.getByRole('status').filter({ hasText: 'Changes saved' })).toBeVisible()
  expect(submitted).toEqual({ name: 'DLQ warning', metric: 'dead', threshold: 25, enabled: true, revision: 0, environment_id: 'env-a' })
})
