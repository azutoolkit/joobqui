import { expect, test } from '@playwright/test'
const base = process.env.CONSOLE_E2E_PATH ?? '/ui/'
const identity = { account_id: 7, organization_id: 'org-a', organization_locked: false, environment_id: null, role: 'admin', organizations: [{ id: 'org-a', name: 'Acme', slug: 'acme', role: 'admin' }], mfa_enrolling: false }
const capabilities = { sign_up: 'closed', access_credential_login: false, mfa: true, recovery: false, sso: { enabled: false, name: 'SSO', only: false } }
test('MFA preserves challenge details after a wrong code without storing credentials', async ({ page }) => {
  await page.route('**/auth/capabilities', r => r.fulfill({ json: capabilities }))
  await page.route('**/v1/console/session', r => r.fulfill({ status: 401, json: { error: { code: 'unauthenticated' } } }))
  await page.route('**/auth/login', r => r.fulfill({ status: 401, json: { error: { code: 'mfa_required', details: { challenge: 'single-use-challenge', expires_in: 300 } } } }))
  let attempts = 0
  await page.route('**/auth/login/mfa', async r => { expect(r.request().postDataJSON().challenge).toBe('single-use-challenge'); attempts++; await r.fulfill(attempts === 1 ? { status: 401, json: { error: { code: 'mfa_code_invalid' } } } : { json: identity }) })
  await page.route('**/v1/environments?*', r => r.fulfill({ json: { environments: [], next_offset: null } }))
  await page.route('**/v1/fleet?*', r => r.fulfill({ json: { environments: [], partial_failure: false, observed_at: new Date().toISOString() } }))
  await page.goto(base)
  await expect(page.getByRole('button', { name: 'Use an access credential' })).toHaveCount(0)
  await page.getByLabel('Email', { exact: true }).fill('person@example.test')
  await page.getByLabel('Password', { exact: true }).fill('password-not-stored')
  await page.getByRole('button', { name: 'Open console', exact: true }).click()
  await page.getByLabel('Authenticator or recovery code').fill('000000')
  await page.getByRole('button', { name: 'Open console', exact: true }).click()
  await expect(page.getByRole('alert')).toContainText('invalid or has already been used')
  await page.getByLabel('Authenticator or recovery code').fill('recovery-code')
  await page.getByRole('button', { name: 'Open console', exact: true }).click()
  await expect(page.getByRole('heading', { name: 'Your fleet, at a glance.' })).toBeVisible()
  expect(await page.evaluate(() => `${JSON.stringify(localStorage)}${JSON.stringify(sessionStorage)}`)).not.toMatch(/password-not-stored|single-use-challenge|recovery-code/)
})
test('required MFA enrollment blocks environment loading until recovery codes are saved', async ({ page }) => {
  let enrolled = false, reads = 0
  await page.route('**/auth/capabilities', r => r.fulfill({ json: capabilities }))
  await page.route('**/v1/console/session', r => r.fulfill({ json: { ...identity, mfa_enrolling: !enrolled } }))
  await page.route('**/auth/mfa', r => r.fulfill({ json: { enabled: enrolled, required: true, recovery_codes: enrolled ? 10 : 0 } }))
  await page.route('**/auth/mfa/setup', r => r.fulfill({ json: { secret: 'TEST-ENROLLMENT-KEY', uri: 'otpauth://totp/test' } }))
  await page.route('**/auth/mfa/enable', async r => { enrolled = true; await r.fulfill({ json: { recovery_codes: ['TEST-RECOVERY-CODE'] } }) })
  await page.route('**/v1/environments?*', async r => { reads++; await r.fulfill({ json: { environments: [], next_offset: null } }) })
  await page.route('**/v1/fleet?*', r => r.fulfill({ json: { environments: [], partial_failure: false, observed_at: new Date().toISOString() } }))
  await page.goto(base)
  await expect(page.getByRole('heading', { name: 'Set up two-factor authentication' })).toBeVisible()
  expect(reads).toBe(0)
  await page.getByRole('button', { name: 'Set up authenticator', exact: true }).click()
  await expect(page.getByText('TEST-ENROLLMENT-KEY')).toBeVisible()
  await page.getByLabel('Authenticator or recovery code').fill('123456')
  await page.getByRole('button', { name: 'Enable two-factor authentication' }).click()
  await expect(page.getByText('TEST-RECOVERY-CODE')).toBeVisible()
  expect(reads).toBe(0)
  await page.getByRole('button', { name: 'I saved my codes' }).click()
  await expect(page.getByRole('heading', { name: 'Your fleet, at a glance.' })).toBeVisible()
  expect(reads).toBeGreaterThan(0)
})

test('SSO MFA continuation preserves OIDC consent and logout clears the browser session', async ({ page }) => {
  let authenticated = false, signedOut = false
  await page.route('**/auth/capabilities', r => r.fulfill({ json: { ...capabilities, sso: { enabled: true, name: 'Organization SSO', only: false } } }))
  await page.route('**/v1/console/session', async r => {
    if (r.request().method() === 'DELETE') {
      expect(r.request().headers()['x-requested-with']).toBe('joobqui')
      authenticated = false; signedOut = true
      await r.fulfill({ json: {} }); return
    }
    await r.fulfill(authenticated ? { json: identity } : { status: 401, json: { error: { code: 'unauthenticated' } } })
  })
  await page.route('**/auth/login/mfa', async r => {
    expect(r.request().postDataJSON()).toEqual({ challenge: 'browser', code: '123456' })
    authenticated = true; await r.fulfill({ json: identity })
  })
  await page.route('**/v1/environments?*', r => r.fulfill({ json: { environments: [], next_offset: null } }))
  await page.route('**/v1/fleet?*', r => r.fulfill({ json: { environments: [], partial_failure: false, observed_at: new Date().toISOString() } }))
  await page.route('**/v1/licensing/authorization?*', r => r.fulfill({ json: { origin: 'https://queues.example', callback_uri: 'https://queues.example/api/v1/saas/callback', eligible: true } }))
  await page.route('**/v1/licensing/authorizations', async r => {
    expect(r.request().postDataJSON()).toMatchObject({ scope: 'selfhost:operate openid', nonce: 'oidc-nonce', state: 'browser-state', challenge: 'pkce-challenge' })
    await r.fulfill({ json: { redirect_uri: 'https://queues.example/api/v1/saas/callback?code=single-use-code&state=browser-state' } })
  })
  await page.route('https://queues.example/**', r => r.fulfill({ contentType: 'text/html', body: '<p>Callback received</p>' }))
  const consent = `${base}authorize?client_id=instance&organization_id=org-a&challenge=pkce-challenge&state=browser-state&redirect_uri=https%3A%2F%2Fqueues.example%2Fapi%2Fv1%2Fsaas%2Fcallback&scope=selfhost%3Aoperate%20openid&nonce=oidc-nonce`
  await page.goto(consent)
  await page.getByLabel('Organization ID', { exact: false }).fill('org-a')
  const link = await page.getByRole('link', { name: 'Sign in with SSO' }).getAttribute('href')
  const continuation = new URL(new URL(link!, 'https://central.example').searchParams.get('continue')!, 'https://central.example')
  expect(continuation.pathname).toBe(`${base}authorize`)
  expect(Object.fromEntries(continuation.searchParams)).toEqual(Object.fromEntries(new URL(consent, 'https://central.example').searchParams))
  await page.goto(`${consent}&mfa=required`)
  await page.getByLabel('Authenticator or recovery code').fill('123456')
  await page.getByRole('button', { name: 'Open console', exact: true }).click()
  await page.getByRole('button', { name: 'Continue to self-hosted console', exact: true }).click()
  await expect(page).toHaveURL('https://queues.example/api/v1/saas/callback?code=single-use-code&state=browser-state')
  await page.goto(base)
  await page.getByRole('button', { name: 'Sign out', exact: true }).click()
  await expect(page.getByLabel('Password', { exact: true })).toBeVisible()
  expect(signedOut).toBe(true)
})
test('the sign-up toggle shows only when the control plane says sign-up is open', async ({ page }) => {
  let policy = 'closed'
  await page.route('**/auth/capabilities', r => r.fulfill({ json: { ...capabilities, sign_up: policy } }))
  await page.route('**/v1/console/session', r => r.fulfill({ status: 401, json: { error: { code: 'unauthenticated' } } }))
  await page.goto(base)
  await expect(page.getByLabel('Email', { exact: true })).toBeVisible()
  await expect(page.getByRole('button', { name: 'New customer? Create an organization' })).toHaveCount(0)
  policy = 'open'
  await page.reload()
  await expect(page.getByRole('button', { name: 'New customer? Create an organization' })).toBeVisible()
})
