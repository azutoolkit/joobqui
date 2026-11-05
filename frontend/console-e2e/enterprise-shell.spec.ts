import { expect, test, type Page } from '@playwright/test'
const base = process.env.CONSOLE_E2E_PATH ?? '/ui/'
const identity = { account_id: 1, organization_id: 'org-a', organization_locked: false, environment_id: null, role: 'admin', organizations: [{ id: 'org-a', slug: 'a', name: 'Acme', role: 'admin' }, { id: 'org-b', slug: 'b', name: 'Northstar Labs', role: 'viewer' }] }

async function signedIn(page: Page, seen: string[] = []) {
  await page.route('**/v1/console/session', route => {
    const organization = route.request().headers()['x-organization-id'] ?? ''
    seen.push(organization)
    const current = identity.organizations.find(item => item.id === organization) ?? identity.organizations[0]!
    return route.fulfill({ json: { ...identity, organization_id: current.id, role: current.role } })
  })
  await page.route('**/v1/environments?*', route => route.fulfill({ json: { environments: [], next_offset: null } }))
  await page.route('**/v1/licensing', route => route.fulfill({ json: { eligible: false, status: 'unlicensed', deployments: [] } }))
}

test('the organization switcher changes the organization the portal asks about', async ({ page }) => {
  const seen: string[] = []
  await signedIn(page, seen)
  await page.goto(base)
  await expect(page.getByRole('heading', { name: 'Organization license overview' })).toBeVisible()
  const switcher = page.getByLabel('Organization', { exact: true })
  await expect(switcher).toHaveValue('org-a')
  await switcher.selectOption('org-b')
  await expect.poll(() => seen.at(-1)).toBe('org-b')
  await expect(switcher).toHaveValue('org-b')
  await page.getByRole('button', { name: 'Account menu', exact: true }).click()
  await expect(page.getByText('viewer access', { exact: true })).toBeVisible()
})

test('the collapsed sidebar keeps every destination reachable and the command palette navigates', async ({ page }) => {
  await signedIn(page)
  await page.goto(base)
  await expect(page.getByRole('heading', { name: 'Organization license overview' })).toBeVisible()
  await page.getByRole('button', { name: 'Collapse sidebar', exact: true }).click()
  await expect(page.getByRole('button', { name: 'Expand sidebar', exact: true })).toHaveAttribute('aria-expanded', 'false')
  await expect(page.getByRole('complementary', { name: 'Workspace navigation' }).getByText('License Portal', { exact: true })).toHaveCount(0)
  const navigation = page.getByRole('navigation', { name: 'Main navigation' })
  for (const label of ['Overview', 'Deployments & licensing', 'Organization admins', 'Audit', 'Security', 'Settings']) await expect(navigation.getByRole('link', { name: label, exact: true })).toBeVisible()
  await page.getByRole('button', { name: 'Switch workspace', exact: true }).click()
  await expect(page.getByLabel('Organization', { exact: true })).toBeFocused()
  await expect(page.getByRole('button', { name: 'Collapse sidebar', exact: true })).toHaveAttribute('aria-expanded', 'true')
  await page.keyboard.press('Control+k')
  const search = page.getByRole('combobox', { name: 'Search commands' })
  await expect(search).toBeFocused()
  await search.fill('Audit')
  await page.keyboard.press('Enter')
  await expect(page).toHaveURL(/\/audit$/)
  await page.getByRole('button', { name: 'Open command palette', exact: true }).click()
  await search.fill('no-such-command')
  await expect(page.getByText('No matching commands', { exact: true })).toBeVisible()
  await page.keyboard.press('Escape')
  await expect(page.getByRole('button', { name: 'Open command palette', exact: true })).toBeFocused()
})

test('the theme toggle switches between the dark and light themes and remembers the choice', async ({ page }) => {
  await signedIn(page)
  await page.goto(base)
  await expect(page.getByRole('heading', { name: 'Organization license overview' })).toBeVisible()
  const html = page.locator('html')
  await expect(html).toHaveAttribute('data-theme', 'joobqui-dark')
  await page.getByRole('button', { name: 'Toggle theme', exact: true }).click()
  await expect(html).toHaveAttribute('data-theme', 'joobqui-light')
  await expect(html).not.toHaveClass(/(^|\s)dark(\s|$)/)
  await page.reload()
  await expect(page.getByRole('heading', { name: 'Organization license overview' })).toBeVisible()
  await expect(html).toHaveAttribute('data-theme', 'joobqui-light')
  await page.getByRole('button', { name: 'Toggle theme', exact: true }).click()
  await expect(html).toHaveAttribute('data-theme', 'joobqui-dark')
})
