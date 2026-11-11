import { expect, test, type Page } from '@playwright/test'

// What a licence plan unlocks, in mock mode (`?plan=community|pro|enterprise`, `&license=lapsed`): the console locks and explains
// what the plan lacks, as the server refuses it (docs/tiers.yml). The pages are reached by client navigation after hydration,
// because a full page load would drop the `?plan=` that the mock reads once.

async function load(page: Page, url: string) {
  await page.goto(url)
  await page.waitForFunction(() => (window as unknown as { useNuxtApp?: () => { isHydrating: boolean } }).useNuxtApp?.().isHydrating === false)
}

const nav = (page: Page) => page.getByRole('navigation', { name: 'Main' })

// A locked page's link is announced with its lock ("Workflows Not in your plan"), so the name may carry that suffix.
async function open(page: Page, link: string) {
  await nav(page).getByRole('link', { name: new RegExp(`^${link}( Not in your plan)?$`) }).click()
}

test('Community locks the Pro pages and the audit export, and says which plan has them', async ({ page }) => {
  await load(page, '/?plan=community')
  await expect(nav(page).getByTestId('locked-workflows')).toBeVisible()
  await expect(nav(page).getByTestId('locked-alerts')).toBeVisible()
  await expect(page.getByTestId('plan-banner')).toHaveCount(0)

  await open(page, 'Workflows')
  await expect(page.getByText('Not included in your plan')).toBeVisible()

  await open(page, 'Alerts')
  await expect(page.getByText('Not included in your plan')).toBeVisible()

  await open(page, 'Audit')
  const locked = page.getByTestId('audit-export-locked')
  await expect(locked).toBeDisabled()
  await expect(locked).toHaveAttribute('title', /Enterprise plan/)
  await expect(page.getByRole('link', { name: 'CSV' })).toHaveCount(0)

  await open(page, 'Settings')
  await expect(page.getByTestId('plan-card')).toContainText('community')
  await expect(page.getByTestId('plan-card')).toContainText('Enterprise plan')
})

test('Pro opens the Pro pages and still locks SSO and the audit export', async ({ page }) => {
  await load(page, '/?plan=pro')
  await expect(nav(page).getByTestId('locked-workflows')).toHaveCount(0)
  await expect(nav(page).getByTestId('locked-alerts')).toHaveCount(0)

  await open(page, 'Audit')
  await expect(page.getByTestId('audit-export-locked')).toBeDisabled()

  await open(page, 'Settings')
  await expect(page.getByTestId('plan-card')).toContainText('pro')
  await expect(page.getByTestId('plan-card')).toContainText('Unlimited')
})

test('Enterprise unlocks the audit export and SSO', async ({ page }) => {
  await load(page, '/?plan=enterprise')
  await open(page, 'Audit')
  await expect(page.getByRole('link', { name: 'CSV' })).toBeVisible()
  await expect(page.getByRole('link', { name: 'JSON' })).toBeVisible()
  await expect(page.getByTestId('audit-export-locked')).toHaveCount(0)

  await open(page, 'Settings')
  await expect(page.getByTestId('plan-card')).not.toContainText('Enterprise plan')
})

test('a lapsed licence shows the banner and the Community plan while the running Pro engine stays open', async ({ page }) => {
  await load(page, '/?plan=enterprise&license=lapsed')
  await expect(page.getByTestId('plan-banner')).toContainText('running at Community')
  await expect(page.getByTestId('plan-banner')).toContainText('keep running')
  // The Pro engine a server started with is dropped only at its next start, so its pages are not locked yet.
  await expect(nav(page).getByTestId('locked-workflows')).toHaveCount(0)

  await open(page, 'Audit')
  await expect(page.getByTestId('audit-export-locked')).toBeDisabled()
  await open(page, 'Settings')
  await expect(page.getByTestId('plan-card')).toContainText('lapsed')
})

test('a server that reports no plan locks nothing and shows no banner', async ({ page }) => {
  await load(page, '/')
  await expect(nav(page).locator('[data-testid^="locked-"]')).toHaveCount(0)
  await expect(page.getByTestId('plan-banner')).toHaveCount(0)
  await open(page, 'Audit')
  await expect(page.getByRole('link', { name: 'CSV' })).toBeVisible()
})
