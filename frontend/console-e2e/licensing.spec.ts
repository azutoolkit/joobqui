import { expect, test } from '@playwright/test'
const base = process.env.CONSOLE_E2E_PATH ?? '/ui/'
const identity = { account_id: 7, organization_id: 'org-a', organization_locked: false, environment_id: null, role: 'admin', organizations: [{ id: 'org-a', name: 'Acme', slug: 'acme', role: 'admin' }] }
test('SaaS password sign-in clears the password and uses the shared session', async ({ page }) => {
  await page.route('**/v1/console/session', route => route.fulfill({ status: 401, json: { error: { code: 'unauthenticated' } } }))
  let submitted: unknown
  await page.route('**/auth/login', async route => { submitted = route.request().postDataJSON(); await route.fulfill({ json: identity }) })
  await page.route('**/v1/environments?*', route => route.fulfill({ json: { environments: [], next_offset: null } }))
  await page.route('**/v1/fleet?*', route => route.fulfill({ json: { environments: [], partial_failure: false, observed_at: new Date().toISOString() } }))
  await page.goto(base)
  await page.getByLabel('Email', { exact: true }).fill('person@example.test')
  await page.getByLabel('Password', { exact: true }).fill('test-password-only')
  await page.getByRole('button', { name: 'Open portal', exact: true }).click()
  await expect(page.getByRole('heading', { name: 'Organization license overview' })).toBeVisible()
  expect(submitted).toEqual({ email: 'person@example.test', password: 'test-password-only' })
  expect(await page.evaluate(() => `${JSON.stringify(localStorage)}${JSON.stringify(sessionStorage)}`)).not.toContain('test-password-only')
})
test('only eligible administrators can register deployments and the secret disappears on a scope change', async ({ page }) => {
  await page.route('**/v1/console/session', route => route.fulfill({ json: identity }))
  await page.route('**/v1/environments?*', route => route.fulfill({ json: { environments: [], next_offset: null } }))
  await page.route('**/v1/licensing', route => route.fulfill({ json: { eligible: true, status: 'active', deployments: [] } }))
  await page.route('**/v1/licensing/deployments', route => route.fulfill({ status: 201, json: { deployment_id: 'deployment-a', organization_id: 'org-a', client_secret: 'private-secret-test-only', callback_uri: 'https://queues.example/api/v1/saas/callback' } }))
  await page.goto(`${base}licensing`)
  await expect(page.getByText('Paid license active', { exact: true })).toBeVisible()
  await page.getByLabel('Deployment HTTPS origin').fill('https://queues.example')
  await page.getByRole('button', { name: 'Register deployment & mint Smart License Key', exact: true }).click()
  await expect(page.getByLabel('Self-contained Smart License Key')).toHaveValue('private-secret-test-only')
  expect(await page.evaluate(() => `${JSON.stringify(localStorage)}${JSON.stringify(sessionStorage)}`)).not.toContain('private-secret-test-only')
  await page.goto(`${base}licensing`)
  await expect(page.getByLabel('Self-contained Smart License Key')).toHaveCount(0)
})
test('unpaid organizations cannot authorize a self-hosted deployment', async ({ page }) => {
  await page.route('**/v1/console/session', route => route.fulfill({ json: identity }))
  await page.route('**/v1/environments?*', route => route.fulfill({ json: { environments: [], next_offset: null } }))
  await page.route('**/v1/licensing/authorization?*', route => route.fulfill({ json: { origin: 'https://queues.example', callback_uri: 'https://queues.example/api/v1/saas/callback', eligible: false } }))
  await page.goto(`${base}authorize?client_id=instance&organization_id=org-a&challenge=test&state=test&redirect_uri=https%3A%2F%2Fqueues.example%2Fapi%2Fv1%2Fsaas%2Fcallback`)
  await expect(page.getByText('This organization needs an active paid self-hosted license.')).toBeVisible()
  await expect(page.getByRole('button', { name: 'Continue to self-hosted console', exact: true })).toBeDisabled()
})
