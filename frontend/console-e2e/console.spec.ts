import { expect, test } from '@playwright/test'
const base = process.env.CONSOLE_E2E_PATH ?? '/ui/'
const identity = { account_id: 1, organization_id: 'org-a', organization_locked: false, environment_id: null, role: 'admin', organizations: [{ id: 'org-a', slug: 'a', name: 'Test organization', role: 'admin' }] }
const licensing = { eligible: true, status: 'active', tier: 'team', max_users: 25, max_deployments: 3, sso_allowed: true, deployments: [{ id: 'deployment-a', origin: 'https://queues.example', name: 'Production', disabled: false, reported_users: 4, reported_version: '1.2.3', last_heartbeat_at: new Date().toISOString() }] }

test('the license portal shows the live organization license, never demo fixtures', async ({ page }) => {
  await page.route('**/v1/console/session', route => route.fulfill({ json: identity }))
  await page.route('**/v1/environments?*', route => route.fulfill({ json: { environments: [], next_offset: null } }))
  await page.route('**/v1/licensing', route => route.fulfill({ json: licensing }))
  await page.goto(base)
  await expect(page.getByRole('heading', { name: 'Organization license overview' })).toBeVisible()
  await expect(page.getByRole('note')).toHaveCount(0)
  const sidebar = page.getByRole('complementary', { name: 'Workspace navigation' })
  await expect(sidebar.locator('svg[viewBox="0 0 32 32"]').first()).toBeVisible()
  await expect(sidebar.getByText('License Portal', { exact: true })).toBeVisible()
  const navigation = page.getByRole('navigation', { name: 'Main navigation' })
  for (const label of ['Overview', 'Deployments & licensing', 'Organization admins', 'Audit', 'Security', 'Settings']) await expect(navigation.getByRole('link', { name: label, exact: true })).toHaveCount(1)
  await expect(navigation.getByRole('link', { name: 'Overview', exact: true })).toHaveAttribute('aria-current', 'page')
  await expect(navigation.getByRole('link', { name: 'Platform creator', exact: true })).toHaveCount(0)
  await expect(page.locator('tbody')).toContainText('https://queues.example')
  await expect(page.locator('tbody')).toContainText('4 / 25')
})
