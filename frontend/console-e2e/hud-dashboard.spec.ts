import { expect, test, type Page } from '@playwright/test'
const base = process.env.CONSOLE_E2E_PATH ?? '/ui/'
const identity = { account_id: 7, organization_id: 'org-a', organization_locked: true, environment_id: null, role: 'admin', organizations: [{ id: 'org-a', slug: 'northstar', name: 'Northstar Labs', role: 'admin' }] }
const environments = Array.from({ length: 8 }, (_, i) => ({ id: `env-${i}`, organization_id: 'org-a', slug: `production-${i}`, name: `Production ${i}`, status: 'connected', credential_revision: 1, observation: { level: 'Durable', observed_at: new Date().toISOString() } }))
const fleet = (size = 8, completed = 90) => ({ observed_at: new Date().toISOString(), partial_failure: false, environments: environments.slice(0, size).map(environment => ({ environment, observed_at: new Date().toISOString(), counters: { processed_total: 100, completed_total: completed, retries_total: 2, delayed: 3, dead: 0 }, error: null })) })
async function auth(page: Page, rows = environments) {
  await page.route('**/v1/console/session', route => route.fulfill({ json: identity }))
  await page.route('**/v1/environments?*', route => route.fulfill({ json: { environments: rows, next_offset: null } }))
}
async function noPageOverflow(page: Page) {
  await expect.poll(() => page.evaluate(() => document.documentElement.scrollHeight <= window.innerHeight + 1 && document.documentElement.scrollWidth <= window.innerWidth + 1)).toBe(true)
}

test('desktop bento tiles fit the viewport at common sizes with the full navigation intact', async ({ page }) => {
  for (const size of [{ width: 1024, height: 768 }, { width: 1280, height: 720 }, { width: 1440, height: 900 }, { width: 1920, height: 1080 }]) {
    await page.setViewportSize(size)
    await page.goto(`${base}?demo=1`)
    await expect(page.getByRole('heading', { name: 'Your fleet, at a glance.' })).toBeVisible()
    await page.evaluate(() => document.fonts.ready)
    await noPageOverflow(page)
    const header = await page.locator('.console-shell-header').boundingBox()
    const heading = await page.getByRole('heading', { name: 'Your fleet, at a glance.' }).boundingBox()
    expect(heading!.y).toBeGreaterThanOrEqual(header!.y + header!.height)
    const tiles = await page.locator('[data-metric-key], .fleet-chart, .fleet-health, .fleet-table').evaluateAll(elements => elements.map(el => { const r = el.getBoundingClientRect(); return { top: r.top, bottom: r.bottom, height: r.height } }))
    expect(tiles).toHaveLength(7)
    for (const tile of tiles) { expect(tile.top).toBeGreaterThanOrEqual(0); expect(tile.bottom).toBeLessThanOrEqual(size.height); expect(tile.height).toBeGreaterThan(80) }
    for (const label of ['Jobs', 'Queues', 'Worker builds', 'Workflow archive', 'Alerts', 'Workflow schedules', 'Access', 'Audit', 'Security', 'Settings']) await expect(page.getByRole('link', { name: label, exact: true })).toHaveCount(1)
  }
})

test('cold skeletons, empty state and dependency errors keep stable bento geometry and visible recovery controls', async ({ page }) => {
  await page.setViewportSize({ width: 1280, height: 720 })
  let releaseAuth!: () => void, releaseFleet!: () => void, requested = false, failed = false
  const waitingAuth = new Promise<void>(resolve => { releaseAuth = resolve })
  const waitingFleet = new Promise<void>(resolve => { releaseFleet = resolve })
  await page.route('**/v1/console/session', async route => { await waitingAuth; await route.fulfill({ json: identity }) })
  await page.route('**/v1/environments?*', route => route.fulfill({ json: { environments: [], next_offset: null } }))
  await page.route('**/v1/fleet?*', async route => { requested = true; await waitingFleet; await route.fulfill(failed ? { status: 503, json: { error: { code: 'control_plane_unavailable' } } } : { json: fleet(0) }) })
  await page.goto(base)
  await expect(page.getByRole('status', { name: 'Loading workspace' })).toBeVisible()
  await noPageOverflow(page)
  const geometry = () => page.locator('[data-metric-key], .fleet-chart, .fleet-health, .fleet-table-viewport').evaluateAll(elements => elements.map(el => { const r = el.getBoundingClientRect(); return { x: r.x, y: r.y, width: r.width, height: r.height } }))
  await page.evaluate(() => document.fonts.ready)
  const cold = await geometry()
  releaseAuth()
  await expect.poll(() => requested).toBe(true)
  await expect(page.getByText('Retrieving environment telemetry…')).toBeVisible()
  expect(await geometry()).toEqual(cold)
  releaseFleet()
  await expect(page.getByRole('heading', { name: 'Your fleet starts here' })).toBeVisible()
  expect(await geometry()).toEqual(cold)
  await expect(page.getByRole('button', { name: 'Connect environment', exact: true })).toBeInViewport()
  failed = true
  await page.getByRole('button', { name: 'Refresh', exact: true }).click()
  await expect(page.getByRole('alert')).toContainText('Live telemetry unavailable')
  await expect(page.getByRole('button', { name: 'Retry telemetry', exact: true })).toBeInViewport()
  await expect(page.getByRole('button', { name: 'Retry connection', exact: true })).toBeInViewport()
  expect(await geometry()).toEqual(cold)
  await noPageOverflow(page)
})

test('Spotlight executes a real scoped refresh and removes page actions after navigation', async ({ page }) => {
  await auth(page, environments.slice(0, 1))
  let requests = 0
  await page.route('**/v1/fleet?*', route => { ++requests; return route.fulfill({ json: fleet(1, 90 + requests) }) })
  await page.route('**/v1/tenant/settings?*', route => route.fulfill({ json: { organization: { id: 'org-a', slug: 'northstar', name: 'Northstar', revision: 1 }, environments: [], observed_at: new Date().toISOString() } }))
  await page.goto(base)
  await expect.poll(() => requests).toBe(1)
  await page.keyboard.press('Meta+k')
  await page.getByRole('combobox', { name: 'Search commands' }).fill('Refresh fleet')
  await expect(page.getByRole('option', { name: /Refresh fleet telemetry/ })).toBeVisible()
  await page.keyboard.press('Enter')
  await expect.poll(() => requests).toBe(2)
  await expect(page.getByRole('region', { name: 'Environment metrics table' })).toContainText('92')
  await page.getByRole('link', { name: 'Settings', exact: true }).click()
  await expect(page.getByRole('heading', { name: 'Settings', exact: true })).toBeVisible()
  await page.keyboard.press('Meta+k')
  await page.getByRole('combobox', { name: 'Search commands' }).fill('Refresh fleet')
  await expect(page.getByText('No matching commands', { exact: true })).toBeVisible()
})

test('dense fleet records scroll by keyboard inside the panel without moving the page', async ({ page }) => {
  await page.setViewportSize({ width: 1280, height: 720 })
  await auth(page)
  await page.route('**/v1/fleet?*', route => route.fulfill({ json: fleet() }))
  await page.goto(base)
  await expect(page.locator('tbody tr')).toHaveCount(8)
  const panel = page.getByRole('region', { name: 'Environment metrics table' })
  await panel.focus()
  await page.keyboard.press('PageDown')
  await expect.poll(() => panel.evaluate(el => el.scrollTop)).toBeGreaterThan(0)
  expect(await page.evaluate(() => window.scrollY)).toBe(0)
  await noPageOverflow(page)
})

test('short and mobile windows retain a readable scrollable fallback without horizontal overflow', async ({ page }) => {
  await page.emulateMedia({ reducedMotion: 'reduce' })
  for (const size of [{ width: 390, height: 844 }, { width: 1280, height: 650 }]) {
    await page.setViewportSize(size)
    await page.goto(`${base}?demo=1`)
    await expect(page.getByRole('heading', { name: 'Your fleet, at a glance.' })).toBeVisible()
    expect(await page.evaluate(() => document.documentElement.scrollHeight > window.innerHeight)).toBe(true)
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1)).toBe(true)
    await page.getByRole('region', { name: 'Environment metrics table' }).scrollIntoViewIfNeeded()
    await expect(page.getByRole('region', { name: 'Environment metrics table' })).toBeInViewport()
  }
})
