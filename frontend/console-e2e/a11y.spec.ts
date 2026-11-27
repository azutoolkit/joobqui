import AxeBuilder from '@axe-core/playwright'
import { expect, test, type Page, type Route } from '@playwright/test'

// The main screens of the licence portal, in both themes: axe finds no serious or critical violation (WCAG 2 A and AA,
// colour contrast included). The API is stubbed as in the other specs of this folder; their fixtures are repeated here
// because a spec file may not import another one. Every screen is filled (rows, badges, notes), so the state colours
// are on the page when it is checked.

const base = process.env.CONSOLE_E2E_PATH ?? '/ui/'
const iso = (days: number) => new Date(Date.now() + days * 86_400_000).toISOString()

const identity = { account_id: 7, organization_id: 'org-a', organization_locked: false, environment_id: null, role: 'admin', organizations: [{ id: 'org-a', name: 'Acme', slug: 'acme', role: 'admin' }], mfa_enrolling: false, platform_admin: false }
const capabilities = { sign_up: 'open', access_credential_login: false, mfa: true, recovery: true, sso: { enabled: false, name: 'SSO', only: false } }
const deployments = [
  { id: 'd1', origin: 'https://queues.example', disabled: false, name: 'Production', reported_users: 4, reported_version: '0.8.0', last_heartbeat_at: iso(0), signed_checkins: true, anomaly_flags: ['instance_limit'] },
  { id: 'd2', origin: 'https://staging.queues.example', disabled: true, name: 'Staging', reported_users: 1, reported_version: '0.7.4', last_heartbeat_at: iso(-3) },
]
const licensing = { eligible: true, status: 'active', tier: 'pro', max_users: 0, max_deployments: 3, sso_allowed: true, manual_override: false, paid_until: iso(30), self_serve_tiers: ['pro'], self_serve_plans: ['pro_monthly', 'pro_yearly'], billing_portal: true, checkout_open: true, deployments, pro_key_ttl_days: 8, pro_key_type: 'paid', pro_key_expires_at: iso(8), max_instances: 2 }
const tokens = [
  { id: 't1', name: 'ci-install', hint: 'jq_enroll_ab12', allowed_origin: 'https://queues.example', max_uses: 3, uses: 1, expires_at: iso(1), revoked: false, active: true, created_at: iso(-1), last_used_at: iso(0) },
  { id: 't2', name: 'leaked', hint: 'jq_enroll_qq00', allowed_origin: null, max_uses: 5, uses: 0, expires_at: iso(2), revoked: true, active: false, created_at: iso(-1), last_used_at: null },
]
const members = [
  { id: '7', email: 'admin@example.test', name: 'Admin', role: 'admin', role_locked: true, active: true },
  { id: '8', email: 'viewer@example.test', name: 'Viewer', role: 'viewer', role_locked: false, active: true },
  { id: '9', email: 'gone@example.test', name: 'Gone', role: 'operator', role_locked: false, active: false },
]
const audit = ['settings.save', 'member.role', 'deployment.disable'].map((action, index) => ({ id: String(40 + index), actor: 'account:7', action, outcome: index === 2 ? 'failure' : 'success', created_at: iso(-index) }))
const device = { user_code: 'WDJBMJHT', origin: 'https://queues.example', name: 'Production', software_version: '0.8.0', client_ip: '203.0.113.9', expires_at: iso(0.005), reconnect: false, reconnect_name: null, eligible: true, disabled: false }
const platform = {
  organizations: [
    { id: 'org-a', slug: 'acme', name: 'Acme', tier: 'pro', status: 'active', max_users: 0, max_deployments: 3, sso_allowed: true, manual_override: false, paid_until: iso(30), active_deployments: 2, pro_key_ttl_days: null },
    { id: 'org-b', slug: 'northstar', name: 'Northstar Labs', tier: 'enterprise', status: 'past_due', max_users: 0, max_deployments: 10, sso_allowed: true, manual_override: true, paid_until: iso(-2), active_deployments: 5, pro_key_ttl_days: 30 },
  ],
  deployments: [
    { id: 'd1', organization_id: 'org-a', organization_name: 'Acme', name: 'Production', origin: 'https://queues.example', disabled: false, last_heartbeat_at: iso(0), reported_users: 4, reported_version: '0.8.0', pro_revoked: false },
    { id: 'd2', organization_id: 'org-b', organization_name: 'Northstar Labs', name: 'Staging', origin: 'https://staging.northstar.example', disabled: true, last_heartbeat_at: iso(-3), reported_users: 12, reported_version: '0.7.4', pro_revoked: true },
  ],
  usage: [
    { organization_id: 'org-a', organization: 'Acme', deployment_id: 'd1', deployment_name: 'Production', instance_id: 'inst-1', worker_count: 6, features: ['workflows', 'batches'], pro_active: true, reported_at: iso(0), servers: 2, instance_count: 2, flags: [] },
    { organization_id: 'org-b', organization: 'Northstar Labs', deployment_id: 'd2', deployment_name: 'Staging', instance_id: 'inst-9', worker_count: 14, features: ['workflows'], pro_active: false, reported_at: iso(-1), servers: 4, instance_count: 5, flags: ['instance_limit'] },
  ],
}

const json = (route: Route, body: unknown, status = 200) => route.fulfill({ status, json: body })

/** Stubs the portal's API for a signed-in admin (or nobody, with `signedIn: false`). */
async function stub(page: Page, { signedIn = true, platformAdmin = false } = {}) {
  await page.route('**/auth/capabilities', route => json(route, capabilities))
  await page.route('**/v1/console/session', route => signedIn ? json(route, { ...identity, platform_admin: platformAdmin }) : json(route, { error: { code: 'unauthenticated' } }, 401))
  await page.route('**/v1/licensing', route => json(route, licensing))
  await page.route('**/v1/licensing/enrollment-tokens', route => json(route, { tokens }))
  await page.route('**/v1/licensing/device/lookup', route => json(route, device))
  await page.route('**/v1/tenant/*?*', (route) => {
    const resource = new URL(route.request().url()).pathname.split('/').pop()
    const observed_at = new Date().toISOString()
    const items = resource === 'access' ? members : resource === 'audit' ? audit : []
    return json(route, { observed_at, items, next_offset: null, ...(resource === 'settings' ? { organization: { id: 'org-a', slug: 'acme', name: 'Acme', revision: 2 } } : {}) })
  })
  await page.route('**/v1/tenant/invitations', route => json(route, { invitations: [{ id: 'i1', email: 'new@example.test', role: 'viewer', created_at: iso(-1), expires_at: iso(6) }] }))
  await page.route('**/v1/tenant/security/clients', route => json(route, { clients: [{ id: 'c1', name: 'terraform', scopes: 'console:read', revoked_at: null }, { id: 'c2', name: 'old-ci', scopes: 'console:read', revoked_at: iso(-4) }] }))
  await page.route('**/auth/mfa', route => json(route, { enabled: true, required: false, recovery_codes: 8 }))
  await page.route('**/v1/platform/organizations', route => json(route, platform.organizations))
  await page.route('**/v1/platform/deployments', route => json(route, platform.deployments))
  await page.route('**/v1/platform/pro-usage', route => json(route, platform.usage))
}

/** Waits until nothing is animating: a contrast check in the middle of a fade reads blended colours. */
async function settled(page: Page) {
  await page.waitForFunction(() => document.getAnimations().every(animation => animation.playState !== 'running' || animation.effect?.getComputedTiming().iterations === Infinity))
}

const serious = async (page: Page) => {
  const { violations } = await new AxeBuilder({ page }).withTags(['wcag2a', 'wcag2aa']).analyze()
  return violations.filter(violation => ['serious', 'critical'].includes(violation.impact ?? '')).map(violation => `${violation.id}: ${violation.nodes[0]?.target.join(' ')}`)
}

interface Screen {
  name: string
  path: string
  /** What shows that the screen has its data. */
  ready: (page: Page) => Promise<void>
  signedIn?: boolean
  platformAdmin?: boolean
}

const heading = (name: string) => (page: Page) => expect(page.getByRole('heading', { name })).toBeVisible()
const screens: Screen[] = [
  { name: 'sign-in', path: '', signedIn: false, ready: heading('Welcome to the License Portal') },
  { name: 'sign-up', path: '?signup=1&plan=pro&billing=yearly', signedIn: false, ready: async (page) => { await heading('Create your customer account')(page); await expect(page.getByText('Plan: Pro, yearly ($1,490 / year)')).toBeVisible() } },
  { name: 'overview', path: '', ready: async (page) => { await heading('Organization license overview')(page); await expect(page.locator('tbody')).toContainText('https://queues.example') } },
  { name: 'licensing', path: 'licensing', ready: async (page) => { await expect(page.getByText('Paid license active', { exact: true })).toBeVisible(); await expect(page.getByText('ci-install')).toBeVisible(); await expect(page.getByText('https://staging.queues.example')).toBeVisible() } },
  { name: 'members', path: 'access', ready: async (page) => { await heading('Members')(page); await expect(page.getByText('gone@example.test')).toBeVisible() } },
  { name: 'audit', path: 'audit', ready: async (page) => { await heading('Audit')(page); await expect(page.getByText('deployment.disable')).toBeVisible() } },
  { name: 'settings', path: 'settings', ready: async (page) => { await expect(page.getByLabel('Organization display name')).toHaveValue('Acme') } },
  { name: 'security', path: 'security', ready: async (page) => { await heading('Two-factor authentication')(page); await expect(page.getByText('8 recovery codes remaining')).toBeVisible(); await expect(page.getByText('terraform')).toBeVisible() } },
  { name: 'connect', path: 'connect?user_code=WDJBMJHT', ready: async (page) => { await heading('Connect a self-hosted server')(page); await expect(page.getByText('203.0.113.9')).toBeVisible() } },
  { name: 'platform', path: 'platform', platformAdmin: true, ready: async (page) => { await heading('Global organizations & connected deployments')(page); await expect(page.getByText('past_due')).toBeVisible(); await expect(page.getByText('instance_limit')).toBeVisible() } },
]

for (const theme of ['dark', 'light'] as const) {
  test.describe(`${theme} theme`, () => {
    for (const screen of screens) {
      test(`${screen.name} has no serious accessibility violation`, async ({ page }) => {
        await page.addInitScript(mode => localStorage.setItem('joobqui.theme', mode), theme)
        await stub(page, { signedIn: screen.signedIn ?? true, platformAdmin: screen.platformAdmin ?? false })
        await page.goto(`${base}${screen.path}`)
        await screen.ready(page)
        await expect(page.locator('html')).toHaveAttribute('data-theme', `joobqui-${theme}`)
        await settled(page)
        expect(await serious(page)).toEqual([])
      })
    }
  })
}

// ---------------------------------------------------------------------------------------------------------------------
// On a phone (360 px wide) no screen scrolls sideways: a wide table scrolls inside its panel.
const sideways = (page: Page) => page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth)

test('at 360 px no screen scrolls sideways, and axe finds nothing serious there either', async ({ browser }) => {
  test.setTimeout(120_000)
  const found: string[] = []
  for (const screen of screens) {
    const context = await browser.newContext({ viewport: { width: 360, height: 800 } })
    const page = await context.newPage()
    await stub(page, { signedIn: screen.signedIn ?? true, platformAdmin: screen.platformAdmin ?? false })
    await page.goto(`${base}${screen.path}`)
    await screen.ready(page)
    const overflow = await sideways(page)
    if (overflow > 0) found.push(`${screen.name}: scrolls sideways by ${overflow}px`)
    await settled(page)
    // What is only true on a phone: a block that fits a desktop scrolls here, and then the keyboard must reach it.
    for (const violation of await serious(page)) found.push(`${screen.name}: ${violation}`)
    await context.close()
  }
  expect(found).toEqual([])
})

// States no other spec opens: what the portal shows once, a checkout that is refused or on its way to Stripe, and the
// platform administrator's actions. In both themes axe finds nothing serious, and at 360 px the page does not scroll
// sideways (a key of several hundred characters wraps inside its block).
const unlicensed = { ...licensing, eligible: false, status: 'unlicensed', tier: null, paid_until: null, billing_portal: false, deployments: [], pro_key_type: 'none', pro_key_expires_at: null }
const post = (page: Page, url: string, answer: (route: Route) => unknown) => page.route(url, route => route.request().method() === 'GET' ? route.fallback() : answer(route))

interface State {
  name: string
  path: string
  platformAdmin?: boolean
  /** Stubs added before the page loads (they win over those of `stub`). */
  before?: (page: Page) => Promise<unknown>
  /** Brings the loaded page to the state. */
  reach: (page: Page) => Promise<void>
}
const states: State[] = [
  {
    name: 'a checkout the server refuses',
    path: 'licensing',
    before: async (page) => {
      await page.route('**/v1/licensing', route => json(route, unlicensed))
      await page.route('**/v1/licensing/checkout', route => json(route, { error: { code: 'checkout_not_open', message: 'not open' } }, 409))
    },
    reach: async (page) => {
      await page.getByRole('button', { name: 'Purchase Pro license' }).click()
      await expect(page.getByRole('alert').filter({ hasText: 'Plans are not on sale yet' })).toBeVisible()
      await expect(page.getByRole('button', { name: 'Purchase Pro license' })).toBeEnabled()
    },
  },
  {
    name: 'a checkout on its way to Stripe',
    path: 'licensing',
    before: async (page) => {
      await page.route('**/v1/licensing', route => json(route, unlicensed))
      await page.route('**/v1/licensing/checkout', () => { /* Stripe has not answered yet */ })
    },
    reach: async (page) => {
      const purchase = page.getByRole('button', { name: 'Purchase Pro license' })
      await purchase.click()
      await expect(purchase).toHaveAttribute('aria-busy', 'true')
      await expect(purchase).toBeDisabled()
    },
  },
  {
    name: 'an enrollment token, shown once',
    path: 'licensing',
    before: page => post(page, '**/v1/licensing/enrollment-tokens', route => json(route, { token: `jq_enroll_${'k'.repeat(180)}`, enrollment_token: tokens[0] }, 201)),
    reach: async (page) => {
      const card = page.getByTestId('enrollment-tokens')
      await card.getByLabel('Name').fill('fleet')
      await card.getByRole('button', { name: 'Create token', exact: true }).click()
      await expect(page.getByTestId('enrollment-token-value')).toContainText('jq_enroll_kkk')
    },
  },
  {
    name: 'a client secret, shown once',
    path: 'security',
    before: page => post(page, '**/v1/tenant/security/clients', route => json(route, { client_id: 'c9', client_secret: 's'.repeat(96) })),
    reach: async (page) => {
      await page.getByLabel('Client name').fill('deploys')
      await page.getByRole('button', { name: 'Create client' }).click()
      await expect(page.getByTestId('client-secret')).toContainText('Client secret: sss')
      await expect(page.getByRole('button', { name: 'Copy secret' })).toBeVisible()
    },
  },
  {
    name: 'recovery codes, shown once',
    path: 'security',
    before: page => post(page, '**/auth/mfa/recovery-codes', route => json(route, { recovery_codes: Array.from({ length: 10 }, (_, index) => `RECOVERY-CODE-${index}-ABCD-EFGH`) })),
    reach: async (page) => {
      await page.getByLabel('Authenticator or recovery code').fill('123456')
      await page.getByRole('button', { name: 'Replace recovery codes' }).click()
      await expect(page.getByTestId('recovery-codes')).toContainText('RECOVERY-CODE-9')
      await expect(page.getByRole('button', { name: 'Copy codes' })).toBeVisible()
    },
  },
  {
    name: 'a platform change that worked',
    path: 'platform',
    platformAdmin: true,
    before: page => post(page, '**/v1/platform/organizations/*/pro-key-ttl', route => json(route, {})),
    reach: async (page) => {
      await page.getByRole('button', { name: 'Save', exact: true }).first().click()
      await expect(page.getByRole('status').filter({ hasText: 'Pro key lifetime updated' })).toBeVisible()
    },
  },
  {
    name: 'a platform change the server refuses',
    path: 'platform',
    platformAdmin: true,
    before: page => post(page, '**/v1/platform/organizations/*/pro-key-ttl', route => json(route, { error: { code: 'invalid_pro_key_ttl', message: 'A Pro key lives 1 to 3650 days.' } }, 422)),
    reach: async (page) => {
      await page.getByRole('button', { name: 'Save', exact: true }).first().click()
      await expect(page.getByRole('alert')).toBeVisible()
    },
  },
]

for (const theme of ['dark', 'light'] as const) {
  test.describe(`${theme} theme, states`, () => {
    for (const state of states) {
      test(`${state.name}: nothing serious for axe, no sideways scroll on a phone`, async ({ page }) => {
        await page.addInitScript(mode => localStorage.setItem('joobqui.theme', mode), theme)
        await stub(page, { platformAdmin: state.platformAdmin ?? false })
        await state.before?.(page)
        await page.goto(`${base}${state.path}`)
        await state.reach(page)
        await settled(page)
        expect(await serious(page)).toEqual([])
        await page.setViewportSize({ width: 360, height: 800 })
        expect(await sideways(page)).toBeLessThanOrEqual(0)
      })
    }
  })
}
