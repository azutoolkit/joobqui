import { expect, test } from '@playwright/test'
import AxeBuilder from '@axe-core/playwright'
const base = process.env.CONSOLE_E2E_PATH ?? '/ui/'
const identity = { account_id: 1, organization_id: 'org-a', organization_locked: false, environment_id: null, role: 'admin', organizations: [{ id: 'org-a', slug: 'a', name: 'Test organization', role: 'admin' }] }
const environments = ['US East', 'Europe'].map((name, i) => ({ id: `env-${i}`, organization_id: 'org-a', slug: `env-${i}`, name, status: 'connected', credential_revision: 1, observation: { level: 'Durable', observed_at: new Date().toISOString(), reasons: ['appendfsync_always'] } }))
const sample = (index: number) => ({ observed_at: new Date().toISOString(), partial_failure: false, environments: [{ environment: environments[index], observed_at: new Date().toISOString(), error: null, counters: { processed_total: 100, completed_total: 90, retries_total: 2, delayed: 3, dead: 1 } }] })

test('explicit demo, themes, workflow inspection, keyboard controls and mobile accessibility', async ({ page }) => {
  await page.goto(`${base}?demo=1`)
  await expect(page.getByRole('heading', { name: 'Your fleet, at a glance.' })).toBeVisible()
  await expect(page.getByRole('note')).toContainText('DEMO MODE')
  expect((await new AxeBuilder({ page }).withTags(['wcag2a', 'wcag2aa', 'wcag21aa']).analyze()).violations).toEqual([])
  await page.getByRole('button', { name: 'Toggle theme', exact: true }).click()
  expect((await new AxeBuilder({ page }).withTags(['wcag2a', 'wcag2aa', 'wcag21aa']).analyze()).violations).toEqual([])
  await page.getByRole('link', { name: 'Workflows', exact: true }).click()
  await page.getByRole('button', { name: 'Inspect Await approval', exact: true }).click()
  await expect(page.locator('aside').last()).toContainText('Waiting for signal')
  await page.getByRole('button', { name: 'Zoom in', exact: true }).click()
  await page.getByRole('button', { name: 'Fit graph to view', exact: true }).click()
  expect((await new AxeBuilder({ page }).withTags(['wcag2a', 'wcag2aa', 'wcag21aa']).analyze()).violations).toEqual([])
  await page.getByLabel('Workspace', { exact: true }).selectOption('demo-labs')
  await expect(page.getByRole('link', { name: 'Connect environment', exact: true })).toHaveCount(0)
  await page.goto(`${base}connect?demo=1`)
  await page.getByLabel('Workspace', { exact: true }).selectOption('demo-labs')
  await expect(page.getByRole('button', { name: 'Probe connection', exact: true })).toBeDisabled()
  await page.setViewportSize({ width: 390, height: 844 })
  await page.getByRole('button', { name: 'Open navigation', exact: true }).click()
  await page.getByRole('link', { name: 'Overview', exact: true }).click()
  await expect(page.getByRole('heading', { name: 'Your fleet, at a glance.' })).toBeVisible()
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1)).toBe(true)
  expect((await new AxeBuilder({ page }).withTags(['wcag2a', 'wcag2aa', 'wcag21aa']).analyze()).violations).toEqual([])
})

test('live failures never substitute demo fixtures', async ({ page }) => {
  await page.route('**/v1/console/session', route => route.fulfill({ json: identity }))
  await page.route('**/v1/environments?*', route => route.fulfill({ json: { environments, next_offset: null } }))
  await page.route('**/v1/fleet?*', route => route.fulfill({ status: 503, json: { error: { code: 'control_plane_unavailable' } } }))
  await page.goto(base)
  await expect(page.getByRole('alert')).toContainText('Live telemetry unavailable')
  await expect(page.getByRole('note')).toHaveCount(0)
  await expect(page.locator('tbody')).not.toContainText('Production · US East')
})

test('environment switching aborts in-flight work and discards a late response', async ({ page }) => {
  let release!: () => void
  let started!: () => void
  const waiting = new Promise<void>(done => { release = done })
  const entered = new Promise<void>(done => { started = done })
  await page.route('**/v1/console/session', route => route.fulfill({ json: identity }))
  await page.route('**/v1/environments?*', route => route.fulfill({ json: { environments, next_offset: null } }))
  await page.route('**/v1/fleet?*', async route => {
    if (route.request().url().includes('environment=env-0')) { started(); await waiting; await route.fulfill({ json: sample(0) }).catch(() => {}); return }
    await route.fulfill({ json: sample(1) })
  })
  await page.goto(base)
  await expect(page.locator('tbody')).toContainText('Europe')
  await page.getByLabel('Environment', { exact: true }).selectOption('env-0')
  await entered
  await page.getByLabel('Environment', { exact: true }).selectOption('env-1')
  await expect(page.locator('tbody')).toContainText('Europe')
  release()
  await expect(page.locator('tbody')).not.toContainText('US East')
  await expect(page.locator('tbody')).toContainText('Europe')
})
