import { expect, test, type Page } from '@playwright/test'
const base = process.env.CONSOLE_E2E_PATH ?? '/ui/'
const identity = { account_id: 7, organization_id: 'org-a', organization_locked: false, environment_id: null, role: 'admin', organizations: [{ id: 'org-a', name: 'Acme', slug: 'acme', role: 'admin' }], mfa_enrolling: false, platform_admin: false }
const capabilities = { sign_up: 'open', access_credential_login: false, mfa: false, recovery: true, sso: { enabled: false, name: 'SSO', only: false } }
const unpaid = { eligible: false, status: 'unlicensed', deployments: [], tier: 'starter', max_users: 5, max_deployments: 1, sso_allowed: false, manual_override: false, paid_until: null, self_serve_tiers: ['pro'], self_serve_plans: ['pro_monthly', 'pro_yearly'], billing_portal: false }
const paid = { ...unpaid, eligible: true, status: 'active', tier: 'pro', paid_until: new Date(Date.now() + 30 * 86400_000).toISOString(), billing_portal: true }

async function shell(page: Page, signedIn: () => boolean) {
  await page.route('**/auth/capabilities', r => r.fulfill({ json: capabilities }))
  await page.route('**/v1/console/session', r => r.fulfill(signedIn() ? { json: identity } : { status: 401, json: { error: { code: 'unauthenticated' } } }))
}

test('sign-up from a pricing button, check your email, verify, sign in, and find the plan preselected', async ({ page }) => {
  let signedIn = false, signup: unknown, verified: unknown, checkout: unknown
  const violations: string[] = []
  page.on('console', message => { if (/content security policy/i.test(message.text())) violations.push(message.text()) })
  await shell(page, () => signedIn)
  await page.route('**/auth/signup', async r => { signup = r.request().postDataJSON(); await r.fulfill({ status: 202, json: { verification: 'sent' } }) })
  await page.route('**/auth/email/verify', async r => { verified = r.request().postDataJSON(); await r.fulfill({ json: {} }) })
  await page.route('**/auth/login', async r => { signedIn = true; await r.fulfill({ json: identity }) })
  await page.route('**/v1/licensing', r => r.fulfill({ json: unpaid }))

  await page.goto(`${base}?signup=1&plan=pro&billing=yearly`)
  await expect(page.getByRole('heading', { name: 'Create your customer account' })).toBeVisible()
  await expect(page.getByText('Plan: Pro, yearly ($1,490 / year)')).toBeVisible()
  await page.getByLabel('Organization name').fill('Acme')
  await page.getByLabel('Username').fill('ada_admin')
  await page.getByLabel('Work email').fill('ada@example.test')
  await page.getByLabel('Password', { exact: true }).fill('a-long-test-password')
  await expect(page.getByRole('button', { name: 'Create account' })).toBeDisabled()
  await page.getByLabel(/I agree, on behalf of my organization/).check()
  await page.getByRole('button', { name: 'Create account' }).click()
  await expect(page.getByRole('heading', { name: 'Check your email' })).toBeVisible()
  await expect(page.getByText('ada@example.test')).toBeVisible()
  expect(signup).toEqual({ email: 'ada@example.test', username: 'ada_admin', password: 'a-long-test-password', organization_name: 'Acme', accept_terms: true })
  expect(violations).toEqual([]) // the portal's content security policy refused nothing on the way
  expect(signedIn).toBe(false)

  const token = 'a'.repeat(64)
  await page.goto(`${base}?recovery=verify#token=${token}`)
  // The verify link asks for the password chosen at sign-up, and sends it with the token.
  await page.getByLabel('Your password').fill('a-long-test-password')
  await page.getByRole('button', { name: 'Verify email address' }).click()
  await expect(page.getByText('Email verified. Sign in to continue.')).toBeVisible()
  expect(verified).toMatchObject({ token, password: 'a-long-test-password' })
  await page.getByLabel('Email', { exact: true }).fill('ada@example.test')
  await page.getByLabel('Password', { exact: true }).fill('a-long-test-password')
  await page.getByRole('button', { name: 'Open portal' }).click()
  await expect.poll(() => signedIn).toBe(true)
  expect(await page.evaluate(() => `${JSON.stringify(localStorage)}${JSON.stringify(sessionStorage)}`)).not.toContain('a-long-test-password')

  await page.goto(`${base}licensing`)
  await expect(page.getByLabel('Pro plan')).toBeChecked()
  await expect(page.getByLabel(/Yearly/)).toBeChecked()
  await page.route('**/v1/licensing/checkout', async r => { checkout = r.request().postDataJSON(); await r.fulfill({ json: { url: 'https://checkout.stripe.com/c/pay/test' } }) })
  await page.route('https://checkout.stripe.com/**', r => r.fulfill({ contentType: 'text/html', body: '<p>Stripe Checkout</p>' }))
  await page.getByRole('button', { name: 'Purchase Pro license' }).click()
  await expect(page.getByText('Stripe Checkout')).toBeVisible()
  expect(checkout).toEqual({ tier: 'pro', billing: 'yearly' })
})

test('the sign-up form carries the terms and privacy box, unticked and required, and the sign-in form does not', async ({ page }) => {
  await shell(page, () => false)
  await page.goto(`${base}?signup=1`)
  const box = page.getByLabel(/I agree, on behalf of my organization/)
  await expect(box).not.toBeChecked()
  await expect(box).toHaveAttribute('required', '')
  const notice = page.getByText('I agree, on behalf of my organization, to the Terms of Service, including automatic renewal, and acknowledge the Privacy Policy.')
  await expect(notice).toBeVisible()
  for (const [name, href] of [['Terms of Service', 'https://www.joobq.io/terms'], ['Privacy Policy', 'https://www.joobq.io/privacy']] as const) {
    const link = notice.getByRole('link', { name })
    await expect(link).toHaveAttribute('href', href)
    await expect(link).toHaveAttribute('target', '_blank')
    await expect(link).toHaveAttribute('rel', 'noopener noreferrer')
  }
  await page.getByRole('button', { name: 'Already have an organization? Sign in' }).click()
  await expect(page.getByLabel('Email', { exact: true })).toBeVisible()
  await expect(page.getByText('I agree, on behalf of my organization')).toHaveCount(0)
})

test('the sign-up form does not open from a pricing link while sign-up is closed', async ({ page }) => {
  await page.route('**/auth/capabilities', r => r.fulfill({ json: { ...capabilities, sign_up: 'closed' } }))
  await page.route('**/v1/console/session', r => r.fulfill({ status: 401, json: { error: { code: 'unauthenticated' } } }))
  await page.goto(`${base}?signup=1&plan=pro&billing=yearly`)
  await expect(page.getByLabel('Email', { exact: true })).toBeVisible()
  await expect(page.getByRole('heading', { name: 'Create your customer account' })).toHaveCount(0)
})

test('after Stripe Checkout the status is polled until the licence is active and the session id leaves the URL', async ({ page }) => {
  let reads = 0
  await shell(page, () => true)
  await page.route('**/v1/licensing', async r => { reads++; await r.fulfill({ json: reads < 3 ? unpaid : paid }) })
  await page.goto(`${base}licensing?checkout=complete&session_id=cs_test_secretish`)
  await expect(page.getByText('Waiting for Stripe to confirm')).toBeVisible()
  await expect(page.getByText('Your licence is active.')).toBeVisible({ timeout: 15_000 })
  expect(reads).toBeGreaterThanOrEqual(3)
  expect(page.url()).not.toContain('session_id')
  expect(page.url()).not.toContain('checkout=complete')
})

test('an active subscription upgrades through the Stripe portal, and Enterprise is contact-sales', async ({ page }) => {
  let portal = 0, checkout = 0
  await shell(page, () => true)
  await page.route('**/v1/licensing', r => r.fulfill({ json: paid }))
  await page.route('**/v1/licensing/portal', async r => { portal++; await r.fulfill({ json: { url: 'https://billing.stripe.com/p/session/test' } }) })
  await page.route('**/v1/licensing/checkout', async r => { checkout++; await r.fulfill({ json: { url: 'https://checkout.stripe.com/c/pay/test' } }) })
  await page.route('https://billing.stripe.com/**', r => r.fulfill({ contentType: 'text/html', body: '<p>Stripe portal</p>' }))
  await page.goto(`${base}licensing`)
  await expect(page.getByLabel('Enterprise plan')).toHaveCount(0)
  await expect(page.locator('[data-tier="enterprise"]').getByRole('link', { name: 'Contact sales' })).toHaveAttribute('href', /^mailto:/)
  await page.getByRole('button', { name: 'Upgrade or change plan' }).click()
  await expect(page.getByText('Stripe portal')).toBeVisible()
  expect(portal).toBe(1)
  expect(checkout).toBe(0)
})

test('a reset link offers only a new password, and the reset says the email is verified too', async ({ page }) => {
  let reset: unknown
  await shell(page, () => false)
  await page.route('**/auth/password/reset', async r => { reset = r.request().postDataJSON(); await r.fulfill({ json: {} }) })
  const token = 'b'.repeat(64)
  await page.goto(`${base}?recovery=reset#token=${token}`)
  await expect(page.getByLabel('Recovery action')).toHaveCount(0)
  await page.getByLabel('New password').fill('a-new-long-password')
  await page.getByRole('button', { name: 'Set new password' }).click()
  await expect(page.getByText('Your password is changed and your email is verified. Sign in with the new password.')).toBeVisible()
  expect(reset).toEqual({ token, password: 'a-new-long-password' })
})

test('a used verify link says so and offers to request a new one', async ({ page }) => {
  await shell(page, () => false)
  await page.route('**/auth/email/verify', r => r.fulfill({ status: 422, json: { error: { code: 'invalid_recovery_token' } } }))
  await page.goto(`${base}?recovery=verify#token=${'c'.repeat(64)}`)
  await page.getByLabel('Your password').fill('a-long-test-password')
  await page.getByRole('button', { name: 'Verify email address' }).click()
  await expect(page.getByText('This link expired or was used. Request a new link.')).toBeVisible()
  await page.getByRole('button', { name: /Request a new link|Request a reset link/ }).click()
  await expect(page.getByLabel('Recovery action')).toHaveValue('forgot')
})

test('forgot password says what happens when no account uses the address', async ({ page }) => {
  let asked: unknown
  await shell(page, () => false)
  await page.route('**/auth/password/forgot', async r => { asked = r.request().postDataJSON(); await r.fulfill({ json: {} }) })
  await page.goto(base)
  await page.getByText('Password and email recovery').click()
  await page.getByLabel('Account email').fill('ada@example.test')
  await page.getByRole('button', { name: 'Continue' }).click()
  await expect(page.getByText('If ada@example.test belongs to an account, a password reset link is on its way.', { exact: false })).toBeVisible()
  await expect(page.getByText('or the address has no account here', { exact: false })).toBeVisible()
  expect(asked).toEqual({ email: 'ada@example.test' })
})
