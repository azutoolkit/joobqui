import { expect, test } from '@playwright/test'
const base = process.env.CONSOLE_E2E_PATH ?? '/ui/'

test('collapsed navigation and keyboard palette keep environment selection accessible', async ({ page }) => {
  await page.goto(`${base}?demo=1`)
  await expect(page.getByRole('heading', { name: 'Your fleet, at a glance.' })).toBeVisible()
  await page.getByRole('button', { name: 'Account menu', exact: true }).click()
  await expect(page.getByText('Workspace account', { exact: true })).toBeVisible()
  await page.getByRole('heading', { name: 'Your fleet, at a glance.' }).click()
  await expect(page.getByText('Workspace account', { exact: true })).toHaveCount(0)
  await page.getByRole('button', { name: 'Collapse sidebar', exact: true }).click()
  await expect(page.getByRole('button', { name: 'Expand sidebar', exact: true })).toHaveAttribute('aria-expanded', 'false')
  await page.getByRole('button', { name: 'Switch environment', exact: true }).click()
  await expect(page.getByLabel('Environment', { exact: true })).toBeFocused()
  await page.keyboard.press('Control+k')
  const search = page.getByRole('combobox', { name: 'Search commands' })
  await expect(search).toBeFocused()
  await search.fill('Europe')
  await page.keyboard.press('Enter')
  await expect(page.getByLabel('Environment', { exact: true })).toHaveValue('demo-acme-1')
  await expect(page.locator('tbody tr')).toHaveCount(1)
  await page.getByRole('button', { name: 'Open command palette', exact: true }).click()
  await search.fill('no-such-command')
  await expect(page.getByText('No matching commands', { exact: true })).toBeVisible()
  await page.keyboard.press('Escape')
  await expect(page.getByRole('button', { name: 'Open command palette', exact: true })).toBeFocused()
})

test('dashboard loading skeletons preserve metric and table geometry', async ({ page }) => {
  const identity = { account_id: 1, organization_id: 'org-a', organization_locked: true, environment_id: null, role: 'admin', organizations: [{ id: 'org-a', slug: 'a', name: 'Workspace', role: 'admin' }] }
  let release!: () => void
  const waiting = new Promise<void>(done => { release = done })
  await page.route('**/v1/console/session', route => route.fulfill({ json: identity }))
  await page.route('**/v1/environments?*', route => route.fulfill({ json: { environments: [], next_offset: null } }))
  await page.route('**/v1/fleet?*', async route => { await waiting; await route.fulfill({ json: { observed_at: new Date().toISOString(), environments: [], partial_failure: false } }) })
  await page.goto(base)
  await expect(page.getByText('Retrieving environment telemetry…')).toBeVisible()
  const cards = page.locator('[data-metric-key]')
  await expect(cards).toHaveCount(4)
  // The production bundle mounts route content asynchronously. Measure the
  // rendered skeleton cards, rather than a detached hydration placeholder.
  for (const card of await cards.all()) await expect(card).toBeVisible()
  const before = await cards.evaluateAll(elements => elements.map(element => { const r = element.getBoundingClientRect(); return { x: r.x, y: r.y, width: r.width, height: r.height } }))
  const regionBefore = await page.getByRole('region', { name: 'Environment metrics table' }).boundingBox()
  release()
  await expect(page.getByRole('heading', { name: 'Your fleet starts here' })).toBeVisible()
  const after = await cards.evaluateAll(elements => elements.map(element => { const r = element.getBoundingClientRect(); return { x: r.x, y: r.y, width: r.width, height: r.height } }))
  expect(after).toEqual(before)
  expect(await page.getByRole('region', { name: 'Environment metrics table' }).boundingBox()).toEqual(regionBefore)
  await expect(page.getByRole('button', { name: 'Connect environment', exact: true })).toBeVisible()
})
