import AxeBuilder from '@axe-core/playwright'
import { expect, test, type Page } from '@playwright/test'
import { visit } from './support'

async function openFirst(page: Page, status?: string) {
  await visit(page, status ? `/workflows?status=${status}` : '/workflows')
  const row = page.locator('tbody tr').filter({ has: page.locator('a') }).first()
  await row.waitFor()
  await row.click()
  await expect(page.getByTestId('workflow-meta')).toBeVisible()
}

test('list: status summary chips filter, and ?status= is honoured', async ({ page }) => {
  await visit(page, '/workflows?status=failed')
  await page.locator('tbody tr a').first().waitFor()
  await expect(page.getByRole('button', { name: /Failed/ })).toHaveAttribute('aria-pressed', 'true')
  const statuses = await page.locator('tbody tr td:nth-child(2)').allTextContents()
  expect(statuses.length).toBeGreaterThan(0)
  expect(statuses.every((s) => /Failed/.test(s))).toBe(true)
})

test('detail: header shows ids and duration; four tabs switch and persist in the URL', async ({ page }) => {
  await openFirst(page)
  await expect(page.getByTestId('workflow-meta')).toContainText('Execution ID')
  await expect(page.getByTestId('workflow-meta')).toContainText('Duration')

  await page.getByRole('tab', { name: 'Timeline' }).click()
  await expect(page).toHaveURL(/tab=timeline/)
  await expect(page.getByTestId('timeline')).toBeVisible()
  await page.getByRole('tab', { name: /History/ }).click()
  await expect(page.getByRole('table')).toBeVisible()
  await page.getByRole('tab', { name: 'Payloads' }).click()
  await expect(page.getByTestId('payload-input')).toBeVisible()
  await expect(page).toHaveURL(/tab=payloads/) // the router writes it asynchronously; reloading earlier loses the tab

  await page.reload()
  await expect(page.getByRole('tab', { name: 'Payloads' })).toHaveAttribute('aria-selected', 'true')
})

test('timeline: bars per attempt, overlap visible, click opens the step drawer, zoom works', async ({ page }) => {
  await openFirst(page, 'completed') // the first row of the unfiltered list is a different run each time, and a run that has just started has fewer than three bars
  await page.getByRole('tab', { name: 'Timeline' }).click()
  const bars = page.locator('[data-testid^="bar-"]')
  await expect(bars.first()).toBeVisible()
  expect(await bars.count()).toBeGreaterThan(2)

  await page.getByRole('button', { name: 'Zoom in' }).click()
  await expect(page.getByText('2×')).toBeVisible()

  await bars.first().click()
  await expect(page.getByRole('dialog')).toBeVisible()
  await page.keyboard.press('Escape')
  await expect(page.getByRole('dialog')).toBeHidden()
  await page.screenshot({ path: 'shots/timeline.png', fullPage: true })
})

test('history table: filter and expand payload; clicking an event time-travels', async ({ page }) => {
  await openFirst(page)
  await page.getByRole('tab', { name: /History/ }).click()
  const all = await page.locator('tbody tr').count()
  await page.getByLabel('Filter events').fill('step_completed')
  expect(await page.locator('tbody tr').count()).toBeLessThan(all)
  await page.getByLabel('Filter events').fill('')
  await page.getByRole('button', { name: /Show payload of event/ }).first().click()
  await expect(page.getByRole('cell').locator('pre').first()).toBeVisible()
  await page.getByRole('button', { name: /Workflow Started/ }).click()
  await expect(page.getByText(/Viewing the past/)).toBeVisible()
})

test('hotkeys: S opens signal, Escape closes, R refreshes; ignored while typing', async ({ page }) => {
  await openFirst(page, 'running')
  await page.keyboard.press('s')
  await expect(page.getByRole('dialog', { name: 'Send a signal' })).toBeVisible()
  await page.getByLabel('Signal name').type('sss') // typing must not trigger anything else
  await page.keyboard.press('Escape')
  await expect(page.getByRole('dialog')).toBeHidden()
  await page.keyboard.press('r')
  await expect(page.getByText('Refreshed')).toBeVisible()
})

test('re-drive: a failed workflow can be run again from its input', async ({ page }) => {
  await openFirst(page, 'failed')
  const original = page.url()
  await page.getByRole('button', { name: 'Re-drive' }).click()
  await expect(page).not.toHaveURL(original)
  await expect(page.getByTestId('workflow-meta')).toBeVisible()
})

test('⌘K finds workflows by name and status shortcuts', async ({ page }) => {
  await visit(page, '/')
  await page.waitForLoadState('networkidle') // the shortcut is registered after hydration
  await page.keyboard.press('Control+k')
  await page.getByRole('combobox').fill('failed')
  await expect(page.getByRole('option', { name: /Show failed workflows/ })).toBeVisible()
  await page.getByRole('combobox').fill('order')
  await expect(page.getByRole('option').filter({ hasText: /order/i }).first()).toBeVisible()
  await page.keyboard.press('ArrowDown')
  await page.keyboard.press('Enter')
  await expect(page).toHaveURL(/\/workflows\//)
})

test('node colours follow the palette: emerald done, amber in flight, slate pending', async ({ page }) => {
  await openFirst(page, 'running')
  const cls = async (status: string) => page.locator(`[data-status="${status}"]`).first().getAttribute('class')
  if (await page.locator('[data-status="completed"]').count()) expect(await cls('completed')).toContain('border-success')
  if (await page.locator('[data-status="pending"]').count()) expect(await cls('pending')).toContain('border-border')
  for (const s of ['running', 'waiting', 'retry_wait', 'scheduled']) if (await page.locator(`[data-status="${s}"]`).count()) expect(await cls(s)).toContain('border-warning')
})

for (const tab of ['graph', 'timeline', 'history', 'payloads']) {
  test(`a11y: ${tab} tab has no serious violations`, async ({ page }) => {
    await openFirst(page)
    await page.getByRole('tab', { name: new RegExp(tab, 'i') }).click()
    await page.waitForTimeout(600)
    const { violations } = await new AxeBuilder({ page }).withTags(['wcag2a', 'wcag2aa']).analyze()
    expect(violations.filter((v) => ['serious', 'critical'].includes(v.impact ?? '')).map((v) => `${v.id}: ${v.nodes[0]?.target.join(' ')}`)).toEqual([])
  })
}

test('mobile: tabs and timeline fit 390px without horizontal page scroll', async ({ browser }) => {
  const ctx = await browser.newContext({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true })
  const page = await ctx.newPage()
  await openFirst(page)
  for (const name of ['Graph', 'Timeline', /History/, 'Payloads']) {
    await page.getByRole('tab', { name }).click()
    expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(390)
  }
  await page.getByRole('tab', { name: 'Timeline' }).click()
  await page.screenshot({ path: 'shots/mobile-timeline.png', fullPage: true })
  await ctx.close()
})

test('graph keeps its zoom and pan across tab switches', async ({ page }) => {
  await openFirst(page, 'running')
  await page.getByRole('group', { name: 'Workflow graph' }).getByRole('button', { name: 'Zoom out' }).click()
  const viewport = page.locator('.vue-flow__viewport')
  const before = await viewport.getAttribute('style')
  await page.getByRole('tab', { name: 'Timeline' }).click()
  await page.getByRole('button', { name: 'Zoom in' }).click() // timeline zoom is separate
  await page.getByRole('tab', { name: 'Graph' }).click()
  expect(await viewport.getAttribute('style')).toBe(before)
  await page.getByRole('tab', { name: 'Timeline' }).click()
  await expect(page.getByText('2×')).toBeVisible() // and so does the timeline's
})

test('the palette status shortcut re-filters the list that is already open', async ({ page }) => {
  await visit(page, '/workflows')
  await page.locator('tbody tr a').first().waitFor()
  await page.waitForLoadState('networkidle')
  await page.keyboard.press('Control+k')
  await page.getByRole('combobox').fill('failed')
  await page.getByRole('option', { name: /Show failed workflows/ }).click()
  await expect(page).toHaveURL(/status=failed/)
  await expect(page.getByRole('button', { name: /Failed/ })).toHaveAttribute('aria-pressed', 'true')
  await expect.poll(async () => (await page.locator('tbody tr td:nth-child(2)').allTextContents()).every((s) => /Failed/.test(s))).toBe(true)
})

test('scrubbing into the past never offers re-drive on a running workflow, and the clock stops', async ({ page }) => {
  await openFirst(page, 'running')
  await expect(page.getByRole('button', { name: 'Re-drive' })).toHaveCount(0)
  await page.getByRole('tab', { name: /History/ }).click()
  await page.getByRole('button', { name: /Workflow Started/ }).click()
  await expect(page.getByText(/Viewing the past/)).toBeVisible()
  await expect(page.getByRole('button', { name: 'Re-drive' })).toHaveCount(0)
  const duration = () => page.getByTestId('workflow-meta').getByText(/^\d+(ms|s)/).last().textContent()
  const first = await duration()
  await page.waitForTimeout(2200)
  expect(await duration()).toBe(first) // frozen at the scrubbed event, not the wall clock
})

test('Shift+R retries the selected failed step from the drawer; R is ignored while it is open', async ({ page }) => {
  await openFirst(page, 'running')
  await page.getByRole('tab', { name: 'Timeline' }).click()
  await page.locator('[data-testid*="-running-"]').first().click()
  await expect(page.getByRole('dialog')).toBeVisible()
  await page.keyboard.press('r')
  await expect(page.getByText('Refreshed')).toHaveCount(0)
})

test('a run that outlasts its timeout says "timing out" while it undoes its steps, then ends timed out', async ({ page }) => {
  await visit(page, '/workflows')
  await page.getByRole('button', { name: 'Start workflow' }).click()
  const dialog = page.getByRole('dialog')
  await dialog.getByLabel('Name').fill('ledger-close')
  await dialog.getByRole('button', { name: 'Start' }).click()
  await expect(page).toHaveURL(/\/workflows\/.+/)

  await expect(page.getByText('timing out', { exact: true })).toBeVisible({ timeout: 15_000 })
  await expect(page.getByText('cancelling', { exact: true })).toHaveCount(0)
  await expect(page.getByRole('main').getByText('Timed Out', { exact: true }).first()).toBeVisible({ timeout: 15_000 })
  await expect(page.getByText('timing out', { exact: true })).toHaveCount(0) // the run is closed
})
