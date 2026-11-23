import { expect, test, type Page } from '@playwright/test'
const base = process.env.CONSOLE_E2E_PATH ?? '/ui/'
type Member = { id: string; email: string; name: string; role: string; role_locked: boolean; active: boolean }
async function setup(page: Page, role = 'admin', members: Member[] = [{ id: '7', email: 'admin@example.test', name: 'Admin', role: 'admin', role_locked: true, active: true }, { id: '8', email: 'viewer@example.test', name: 'Viewer', role: 'viewer', role_locked: false, active: true }]) {
  await page.route('**/v1/console/session', route => route.fulfill({ json: { account_id: 7, organization_id: 'org-a', organization_locked: true, environment_id: null, role, organizations: [{ id: 'org-a', name: 'Northstar Labs', slug: 'northstar', role }] } }))
  await page.route('**/v1/tenant/*?*', route => {
    const resource = new URL(route.request().url()).pathname.split('/').pop()
    const observed_at = new Date().toISOString()
    const items = resource === 'access' ? members : resource === 'audit' ? [{ id: '42', actor: 'account:7', action: 'settings.save', outcome: 'success', created_at: observed_at }] : []
    return route.fulfill({ json: { observed_at, items, next_offset: null, ...(resource === 'settings' ? { organization: { id: 'org-a', slug: 'northstar', name: 'Northstar Labs', revision: 2 } } : {}) } })
  })
}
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
  let submitted: unknown, method = ''
  await page.route('**/v1/tenant/settings', async route => { method = route.request().method(); submitted = route.request().postDataJSON(); await route.fulfill({ status: 409, json: { error: { code: 'settings_changed' } } }) })
  await page.goto(`${base}settings`)
  await expect(page.getByText('slug northstar')).toBeVisible()
  await expect(page.getByText('Environment availability')).toHaveCount(0)
  await expect(page.getByRole('link', { name: /Register a self-hosted deployment/ })).toHaveAttribute('href', /\/licensing$/)
  await page.getByLabel('Organization display name').fill('Renamed workspace')
  await page.getByRole('button', { name: 'Save organization', exact: true }).click()
  await expect(page.getByRole('alert')).toContainText('This record changed')
  expect(method).toBe('PUT')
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
test('member roles are sent as chosen and shown as the server keeps them', async ({ page }) => {
  const members: Member[] = [{ id: '7', email: 'admin@example.test', name: 'Admin', role: 'admin', role_locked: true, active: true }, { id: '8', email: 'ops@example.test', name: 'Ops', role: 'viewer', role_locked: false, active: true }]
  await setup(page, 'admin', members)
  const saves: { method: string; path: string; body: { email: string; role: string } }[] = []
  await page.route('**/v1/tenant/access/*', async route => {
    const request = route.request(), body = request.postDataJSON()
    saves.push({ method: request.method(), path: new URL(request.url()).pathname, body })
    const known = members.find(m => m.email === body.email)
    if (known) Object.assign(known, { role: body.role, role_locked: true })
    else invitations.push({ id: 'inv-1', email: body.email, role: body.role, created_at: '2026-11-23T10:00:00Z', expires_at: '2026-11-30T10:00:00Z' })
    await route.fulfill({ json: { invited: !known } })
  })
  const invitations: { id: string; email: string; role: string; created_at: string; expires_at: string }[] = []
  const revoked: string[] = []
  await page.route('**/v1/tenant/invitations', route => route.fulfill({ json: { items: invitations, observed_at: '2026-11-23T10:00:00Z' } }))
  await page.route('**/v1/tenant/invitations/*', async route => {
    const id = new URL(route.request().url()).pathname.split('/').pop()!
    revoked.push(`${route.request().method()} ${id}`); invitations.splice(0)
    await route.fulfill({ json: {} })
  })
  await page.goto(`${base}access`)
  const role = page.getByLabel('Role for ops@example.test')
  await expect(role).toHaveValue('viewer')
  await role.selectOption('operator')
  await expect(page.getByRole('status').filter({ hasText: 'Changes saved' })).toBeVisible()
  expect(saves.at(-1)).toEqual({ method: 'PUT', path: '/v1/tenant/access/8', body: { email: 'ops@example.test', role: 'operator' } })
  await expect(role).toHaveValue('operator')
  await page.reload()
  await expect(page.getByLabel('Role for ops@example.test')).toHaveValue('operator')
  // An address that is not a member is invited: nobody is added until they accept.
  await page.getByLabel('Email to invite').fill('new@example.test')
  await page.getByLabel('Membership role').selectOption('operator')
  await page.getByRole('button', { name: 'Invite or update member' }).click()
  await expect(page.getByRole('status').filter({ hasText: 'Invitation sent' })).toBeVisible()
  expect(saves.at(-1)).toEqual({ method: 'PUT', path: '/v1/tenant/access/new', body: { email: 'new@example.test', role: 'operator' } })
  await expect(page.getByLabel('Role for new@example.test')).toHaveCount(0)
  const open = page.getByTestId('invitations')
  await expect(open).toContainText('new@example.test')
  await open.getByRole('button', { name: 'Revoke invitation for new@example.test' }).click()
  await expect(page.getByRole('status').filter({ hasText: 'Invitation revoked' })).toBeVisible()
  expect(revoked).toEqual(['DELETE inv-1'])
  await expect(open).toHaveCount(0)
  await expect(page.locator('[data-testid="member-role"]')).toHaveText('admin')
})
test('an invitation link shows what it is for and joins only when accepted', async ({ page }) => {
  await setup(page, 'viewer', [])
  const calls: string[] = []
  await page.route('**/v1/invitations/preview', async route => {
    calls.push(`preview ${route.request().postDataJSON().token}`)
    await route.fulfill({ json: { organization: 'Acme Queues', role: 'operator', expires_at: '2026-11-30T10:00:00Z' } })
  })
  await page.route('**/v1/invitations/accept', async route => {
    calls.push(`accept ${route.request().postDataJSON().token}`)
    await route.fulfill({ json: { organization_id: 'org-acme', organization: 'Acme Queues', role: 'operator' } })
  })
  await page.goto(`${base}?invitation=tok-en_1234567890abcdef`)
  const card = page.getByTestId('invitation')
  await expect(card).toContainText('You are invited to join Acme Queues')
  await expect(card).toContainText('operator')
  expect(calls).toEqual(['preview tok-en_1234567890abcdef']) // opening the link joins nothing
  await card.getByRole('button', { name: 'Accept invitation' }).click()
  await expect(card.getByRole('status')).toContainText('You joined Acme Queues as operator')
  expect(calls.at(-1)).toBe('accept tok-en_1234567890abcdef')
  await card.getByRole('button', { name: 'Close' }).click()
  await expect(card).toHaveCount(0)
  expect(new URL(page.url()).searchParams.has('invitation')).toBe(false)
})

test('an invitation for another address says to sign in with the invited one', async ({ page }) => {
  await setup(page, 'viewer', [])
  await page.route('**/v1/invitations/preview', route => route.fulfill({ status: 403, json: { error: { code: 'invitation_for_another_account' } } }))
  await page.goto(`${base}?invitation=tok-en_1234567890abcdef`)
  await expect(page.getByTestId('invitation').getByRole('alert')).toContainText('for another email address')
})
