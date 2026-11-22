import { expect, test } from '@playwright/test'
const base = process.env.CONSOLE_E2E_PATH ?? '/ui/'
const identity = { account_id: 7, organization_id: 'org-a', organization_locked: false, environment_id: null, role: 'admin', organizations: [{ id: 'org-a', name: 'Acme', slug: 'acme', role: 'admin' }] }
test('SaaS password sign-in clears the password and uses the shared session', async ({ page }) => {
  await page.route('**/v1/console/session', route => route.fulfill({ status: 401, json: { error: { code: 'unauthenticated' } } }))
  let submitted: unknown
  await page.route('**/auth/login', async route => { submitted = route.request().postDataJSON(); await route.fulfill({ json: identity }) })
  await page.goto(base)
  await page.getByLabel('Email', { exact: true }).fill('person@example.test')
  await page.getByLabel('Password', { exact: true }).fill('test-password-only')
  await page.getByRole('button', { name: 'Open portal', exact: true }).click()
  await expect(page.getByRole('heading', { name: 'Organization license overview' })).toBeVisible()
  expect(submitted).toEqual({ email: 'person@example.test', password: 'test-password-only' })
  expect(await page.evaluate(() => `${JSON.stringify(localStorage)}${JSON.stringify(sessionStorage)}`)).not.toContain('test-password-only')
})
test('the licensing page lists connected servers and offers no licence key to copy', async ({ page }) => {
  await page.route('**/v1/console/session', route => route.fulfill({ json: identity }))
  await page.route('**/v1/licensing', route => route.fulfill({ json: { eligible: true, status: 'active', deployments: [{ id: 'd1', origin: 'https://queues.example', disabled: false, name: 'Prod' }] } }))
  await page.goto(`${base}licensing`)
  await expect(page.getByText('Paid license active', { exact: true })).toBeVisible()
  await expect(page.getByTestId('connect-howto')).toContainText('approve the code')
  await expect(page.getByText('https://queues.example')).toBeVisible()
  await expect(page.getByRole('button', { name: /Register deployment/ })).toHaveCount(0)
  await expect(page.getByRole('button', { name: 'Rotate key' })).toHaveCount(0)
})
const device = { user_code: 'WDJB-MJHT', origin: 'https://queues.example', name: 'Prod', software_version: '0.1.0', client_ip: '198.51.100.7', expires_at: new Date(Date.now() + 600_000).toISOString(), reconnect: true, reconnect_name: 'Prod', eligible: true, disabled: false }
test('approving a device code shows what the server declared, warns about phishing, and approves the code', async ({ page }) => {
  await page.route('**/v1/console/session', route => route.fulfill({ json: identity }))
  let looked = ''
  await page.route('**/v1/licensing/device/lookup', async route => { expect(route.request().method()).toBe('POST'); looked = route.request().postDataJSON().user_code; await route.fulfill({ json: device }) })
  let approved: unknown
  await page.route('**/v1/licensing/device/approve', async route => { approved = route.request().postDataJSON(); await route.fulfill({ json: device }) })
  await page.goto(`${base}connect?user_code=wdjb-mjht`)
  await expect(page.getByTestId('phishing-warning')).toContainText('Only approve a code your own server is showing you')
  const request = page.getByTestId('device-request')
  await expect(request).toContainText('https://queues.example')
  await expect(request).toContainText('198.51.100.7')
  await expect(request).toContainText('0.1.0')
  await expect(request).toContainText('Acme')
  await expect(page.getByText('a server already running at this address')).toBeVisible()
  expect(looked).toBe('WDJBMJHT')
  await page.getByRole('button', { name: 'Approve and reconnect', exact: true }).click()
  await expect(page.getByTestId('device-outcome')).toContainText('Approved')
  expect(approved).toEqual({ user_code: 'WDJB-MJHT' })
})
test('denying a device code tells the server it was refused', async ({ page }) => {
  await page.route('**/v1/console/session', route => route.fulfill({ json: identity }))
  await page.route('**/v1/licensing/device/lookup', route => route.fulfill({ json: { ...device, reconnect: false, reconnect_name: null } }))
  let denied: unknown
  await page.route('**/v1/licensing/device/deny', async route => { denied = route.request().postDataJSON(); await route.fulfill({ json: device }) })
  await page.goto(`${base}connect`)
  await page.getByLabel('Code from your server').fill('WDJB-MJHT')
  await page.getByRole('button', { name: 'Look up', exact: true }).click()
  await page.getByRole('button', { name: 'Deny', exact: true }).click()
  await expect(page.getByTestId('device-outcome')).toContainText('Denied')
  expect(denied).toEqual({ user_code: 'WDJB-MJHT' })
})
test('an unpaid organization cannot approve a device code', async ({ page }) => {
  await page.route('**/v1/console/session', route => route.fulfill({ json: identity }))
  await page.route('**/v1/licensing/device/lookup', route => route.fulfill({ json: { ...device, eligible: false, reconnect: false } }))
  await page.goto(`${base}connect?user_code=WDJB-MJHT`)
  await expect(page.getByText('This organization needs an active paid self-hosted license.')).toBeVisible()
  await expect(page.getByRole('button', { name: 'Approve', exact: true })).toBeDisabled()
})
test('an unknown or expired code is refused without details', async ({ page }) => {
  await page.route('**/v1/console/session', route => route.fulfill({ json: identity }))
  await page.route('**/v1/licensing/device/lookup', route => route.fulfill({ status: 404, json: { error: { code: 'invalid_user_code' } } }))
  await page.goto(`${base}connect?user_code=BBBB-CCCC`)
  await expect(page.getByText('That code is not valid')).toBeVisible()
  await expect(page.getByTestId('device-request')).toHaveCount(0)
})
test('enrollment tokens: created once, listed by hint, revoked', async ({ page }) => {
  await page.route('**/v1/console/session', route => route.fulfill({ json: identity }))
  await page.route('**/v1/licensing', route => route.fulfill({ json: { eligible: true, status: 'active', deployments: [], max_instances: 5 } }))
  const listed = { id: 't1', name: 'fleet', hint: 'jq_enroll_ab12', allowed_origin: null, max_uses: 3, uses: 0, expires_at: new Date(Date.now() + 86_400_000).toISOString(), revoked: false, active: true, created_at: new Date().toISOString(), last_used_at: null }
  await page.route('**/v1/licensing/enrollment-tokens', async route => {
    if (route.request().method() === 'POST') {
      expect(route.request().postDataJSON()).toEqual({ name: 'fleet', allowed_origin: 'https://jobs.example', expires_in_hours: 48, max_uses: 3 })
      await route.fulfill({ status: 201, json: { token: 'jq_enroll_test-only-token', enrollment_token: listed } })
    } else await route.fulfill({ json: { tokens: [] } })
  })
  let revoked = false
  await page.route('**/v1/licensing/enrollment-tokens/t1/revoke', async route => { revoked = true; await route.fulfill({ json: {} }) })
  await page.goto(`${base}licensing`)
  const card = page.getByTestId('enrollment-tokens')
  await card.getByLabel('Name').fill('fleet')
  await card.getByLabel('Only for this address (optional)').fill('https://jobs.example')
  await card.getByLabel('Valid for (hours)').fill('48')
  await card.getByLabel('Uses').fill('3')
  await card.getByRole('button', { name: 'Create token', exact: true }).click()
  await expect(page.getByTestId('enrollment-token-created').getByRole('textbox')).toHaveValue('jq_enroll_test-only-token')
  await expect(card).toContainText('jq_enroll_ab12…')
  await card.getByRole('button', { name: 'Revoke', exact: true }).click()
  await expect(card).toContainText('Revoked')
  expect(revoked).toBe(true)
  await expect(page.getByTestId('enrollment-token-created')).toHaveCount(0)
})
test('the licensing page warns about a licence used by more instances than expected', async ({ page }) => {
  await page.route('**/v1/console/session', route => route.fulfill({ json: identity }))
  await page.route('**/v1/licensing', route => route.fulfill({ json: { eligible: true, status: 'active', max_instances: 2, deployments: [{ id: 'd1', origin: 'https://queues.example', disabled: false, name: 'Prod', anomaly_flags: ['instance_limit_exceeded'], signed_checkins: true }] } }))
  await page.route('**/v1/licensing/enrollment-tokens', route => route.fulfill({ json: { tokens: [] } }))
  await page.goto(`${base}licensing`)
  await expect(page.getByTestId('anomaly-banner')).toContainText('more than 2 instances at once')
  await expect(page.getByText('Flagged', { exact: true })).toBeVisible()
  await expect(page.getByText('Signed', { exact: true })).toBeVisible()
})
test('unpaid organizations cannot authorize a self-hosted deployment', async ({ page }) => {
  await page.route('**/v1/console/session', route => route.fulfill({ json: identity }))
  await page.route('**/v1/licensing/authorization?*', route => route.fulfill({ json: { origin: 'https://queues.example', callback_uri: 'https://queues.example/api/v1/saas/callback', eligible: false } }))
  await page.goto(`${base}authorize?client_id=instance&organization_id=org-a&challenge=test&state=test&redirect_uri=https%3A%2F%2Fqueues.example%2Fapi%2Fv1%2Fsaas%2Fcallback`)
  await expect(page.getByText('This organization needs an active paid self-hosted license.')).toBeVisible()
  await expect(page.getByRole('button', { name: 'Continue to self-hosted console', exact: true })).toBeDisabled()
})
test('the Pro key card starts the 14-day trial, shows no key to copy, and then how to connect a server', async ({ page }) => {
  await page.route('**/v1/console/session', route => route.fulfill({ json: identity }))
  const ends = new Date(Date.now() + 14 * 86400 * 1000).toISOString()
  let started = false, requested: unknown
  await page.route('**/v1/licensing', route => route.fulfill({ json: started
    ? { eligible: true, status: 'active', deployments: [], tier: 'pro', pro_key_type: 'trial', trial_until: ends, trial_used: true }
    : { eligible: false, status: 'unlicensed', deployments: [], pro_key_type: 'none', trial_used: false } }))
  await page.route('**/v1/licensing/pro-token', async route => { requested = route.request().postDataJSON(); started = true; await route.fulfill({ status: 201, json: { token: null, type: 'trial', tier: 'pro', expires_at: ends } }) })
  await page.goto(`${base}licensing`)
  const card = page.getByTestId('pro-key-card')
  await expect(card.getByRole('button', { name: 'Start 14-day trial', exact: true })).toBeVisible()
  await expect(page.getByTestId('connect-howto')).toHaveCount(0)
  await expect(page.getByRole('button', { name: /developer/i })).toHaveCount(0)
  await expect(card).not.toContainText(/developer/i)
  await card.getByRole('button', { name: 'Start 14-day trial', exact: true }).click()
  expect(requested).toEqual({ type: 'trial' })
  await expect(page.getByTestId('trial-started')).toContainText('there is no key to copy')
  await expect(page.getByTestId('pro-key-minted')).toHaveCount(0) // a trial is not a key any more
  await expect(page.getByText('Your 14-day trial has started.')).toBeVisible()
  await expect(page.getByTestId('trial-running')).toBeVisible()
  await expect(page.getByTestId('connect-howto')).toBeVisible()
  // Used once: the button is gone.
  await expect(card.getByRole('button', { name: 'Start 14-day trial', exact: true })).toHaveCount(0)
})

test('an organization whose trial is over is told so and offered no second one', async ({ page }) => {
  await page.route('**/v1/console/session', route => route.fulfill({ json: identity }))
  await page.route('**/v1/licensing', route => route.fulfill({ json: { eligible: false, status: 'active', deployments: [], pro_key_type: 'none', trial_until: null, trial_used: true } }))
  await page.goto(`${base}licensing`)
  await expect(page.getByTestId('trial-used')).toBeVisible()
  await expect(page.getByRole('button', { name: 'Start 14-day trial', exact: true })).toHaveCount(0)
})
