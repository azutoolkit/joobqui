import { expect, test } from '@playwright/test'
const base = process.env.CONSOLE_E2E_PATH ?? '/ui/'
const identity = { account_id: 1, organization_id: 'org-a', organization_locked: false, environment_id: null, role: 'admin', organizations: [{ id: 'org-a', slug: 'a', name: 'Test organization', role: 'admin' }] }
const environments = ['US East', 'Europe'].map((name, i) => ({ id: `env-${i}`, organization_id: 'org-a', slug: `env-${i}`, name, status: 'connected', credential_revision: 1, observation: { level: 'Durable', observed_at: new Date().toISOString(), reasons: ['appendfsync_always'] } }))

test('live failures never substitute demo fixtures', async ({ page }) => {
  await page.route('**/v1/console/session', route => route.fulfill({ json: identity }))
  await page.route('**/v1/environments?*', route => route.fulfill({ json: { environments, next_offset: null } }))
  await page.route('**/v1/fleet?*', route => route.fulfill({ status: 503, json: { error: { code: 'control_plane_unavailable' } } }))
  await page.goto(base)
  await expect(page.getByRole('alert')).toContainText('Live telemetry unavailable')
  await expect(page.getByRole('note')).toHaveCount(0)
  await expect(page.locator('tbody')).not.toContainText('Production · US East')
})
