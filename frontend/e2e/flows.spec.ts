import AxeBuilder from '@axe-core/playwright'
import { expect, test } from '@playwright/test'
import { visit } from './support'

test('workflow detail: graph, step panel, history drawer and time travel', async ({ page }) => {
  await visit(page, '/workflows?tab=runs')
  await page.locator('tbody tr').filter({ has: page.locator('a') }).first().click()
  await expect(page).toHaveURL(/\/workflows\/.+/)

  const graph = page.getByRole('group', { name: 'Workflow graph' })
  const nodes = graph.locator('[data-testid^="step-"]')
  await expect(nodes.first()).toBeVisible()
  expect(await nodes.count()).toBeGreaterThan(2)

  await nodes.first().click()
  const drawer = page.getByRole('dialog')
  await expect(drawer.getByText(/attempt \d+\/\d+/)).toBeVisible()
  await drawer.getByRole('button', { name: /Step Started/ }).first().click() // time travel from the step's own events
  await page.keyboard.press('Escape')
  await expect(page.getByText(/Viewing the past/)).toBeVisible()
  await page.getByRole('button', { name: 'Live', exact: true }).click()
  await expect(page.getByText(/Viewing the past/)).toBeHidden()
  await page.screenshot({ path: 'shots/workflow-detail.png', fullPage: true })
})

test('queues: pausing is optimistic', async ({ page }) => {
  await visit(page, '/queues')
  const card = page.getByTestId('queue-default')
  await card.getByRole('button', { name: 'Pause' }).click()
  await expect(card.getByText('Paused', { exact: true })).toBeVisible() // before any server round trip completes
  await expect(page.getByText('default paused').first()).toBeVisible()
})

test('dead letters: bulk re-drive removes the selected rows', async ({ page }) => {
  await visit(page, '/dlq')
  const rows = page.getByRole('row')
  await expect(page.getByRole('checkbox', { name: /^Select (?!all)/ }).first()).toBeVisible()
  const before = await rows.count()
  await page.getByRole('checkbox', { name: /^Select (?!all)/ }).nth(0).click()
  await page.getByRole('checkbox', { name: /^Select (?!all)/ }).nth(1).click()
  await expect(page.getByText('2 selected')).toBeVisible()
  await page.getByRole('button', { name: 'Re-drive' }).click()
  await expect(page.getByText(/2 re-driven/)).toBeVisible()
  expect(await rows.count()).toBe(before - 2)
})

test('command palette opens with the keyboard and navigates', async ({ page }) => {
  await visit(page, '/')
  await page.getByLabel('Open command palette').waitFor()
  await page.waitForLoadState('networkidle') // the page is rendered on the server; the shortcut is registered once it hydrates
  await page.keyboard.press('Control+k')
  const box = page.getByRole('combobox')
  await expect(box).toBeVisible()
  await box.fill('work')
  await page.keyboard.press('Enter')
  await expect(page).toHaveURL(/\/workflows$/)
})

test('theme choice persists across reloads', async ({ page }) => {
  await visit(page, '/settings')
  // A click before hydration reaches the server-rendered switch, which does nothing.
  await page.waitForFunction(() => (window as unknown as { useNuxtApp?: () => { isHydrating: boolean } }).useNuxtApp?.().isHydrating === false)
  await page.getByRole('tab', { name: 'Appearance' }).click()
  await page.getByRole('switch', { name: 'Dark theme' }).click()
  await expect(page.locator('html')).not.toHaveClass(/dark/)
  await page.reload()
  await expect(page.locator('html')).not.toHaveClass(/dark/)
})

test('numbers stream in without a reload', async ({ page }) => {
  await visit(page, '/')
  const value = page.getByTestId('kpi-value').nth(1)
  await expect(value).toBeVisible()
  const first = await value.textContent()
  await expect.poll(async () => value.textContent(), { timeout: 15_000 }).not.toBe(first)
})

test('overview: the latency chart can be narrowed to one queue and back', async ({ page }) => {
  await visit(page, '/')
  const picker = page.getByRole('combobox', { name: 'Latency of queue' })
  await expect(picker).toBeVisible()
  await picker.click()
  const options = page.getByRole('option')
  await expect(options.first()).toHaveText('All queues')
  await options.nth(1).click()
  await expect(page.getByText(/Time from start to finish · \w+/)).toBeVisible()
  await picker.click()
  await page.getByRole('option', { name: 'All queues' }).click()
  await expect(page.getByText('Time from start to finish', { exact: true })).toBeVisible()
})

for (const route of ['/', '/workflows', '/queues', '/dlq', '/workers', '/settings']) {
  test(`mobile ${route}: no horizontal scroll`, async ({ browser }) => {
    const ctx = await browser.newContext({ viewport: { width: 390, height: 844 } })
    const page = await ctx.newPage()
    await visit(page, route)
    await page.waitForTimeout(800)
    const overflow = await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth)
    expect(overflow).toBeLessThanOrEqual(0)
    await page.screenshot({ path: `shots/mobile${route === '/' ? '-index' : route.replace('/', '-')}.png`, fullPage: true })
    await ctx.close()
  })

  test(`a11y ${route}: no serious violations`, async ({ page }) => {
    await visit(page, route)
    await page.waitForTimeout(800)
    const { violations } = await new AxeBuilder({ page }).withTags(['wcag2a', 'wcag2aa']).analyze()
    const bad = violations.filter((v) => v.impact === 'serious' || v.impact === 'critical')
    expect(bad.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).slice(0, 3).join(' | ')}`)).toEqual([])
  })
}

// Every page at the narrowest phone width in use (360 px) and at a tablet's (768 px): the page itself never scrolls
// sideways. A wide table scrolls inside its own container.
const EVERY_ROUTE = ['/', '/workflows', '/workflows?tab=runs', '/workflows/order-fulfilment-c4b7', '/workflows/order-fulfilment-c4b7?tab=timeline', '/workflows/order-fulfilment-c4b7?tab=history', '/workflow-schedules', '/workflow-builds', '/workflow-archive', '/queues', '/queues/default', '/jobs', '/dlq', '/workers', '/alerts', '/schedules', '/access', '/audit', '/security', '/settings', '/login', '/signup', '/forgot', '/setup']
for (const width of [360, 768]) {
  test(`${width}px wide: no page scrolls sideways`, async ({ browser }) => {
    test.setTimeout(120_000)
    const ctx = await browser.newContext({ viewport: { width, height: 800 } })
    const page = await ctx.newPage()
    const wide: string[] = []
    for (const route of EVERY_ROUTE) {
      await visit(page, route)
      await page.waitForTimeout(600)
      const overflow = await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth)
      if (overflow > 0) wide.push(`${route}: ${overflow}px`)
      // What is only true on a phone: a block that fits a desktop scrolls here, and then the keyboard must reach it.
      if (width === 360) {
        const { violations } = await new AxeBuilder({ page }).withRules(['scrollable-region-focusable']).analyze()
        for (const violation of violations) wide.push(`${route}: ${violation.id}: ${violation.nodes.map((n) => n.target.join(' ')).slice(0, 2).join(' | ')}`)
      }
    }
    expect(wide).toEqual([])
    await ctx.close()
  })
}

// Reduced motion (assets/css/main.css): nothing transitions or fades, and a spinner that says "busy" keeps turning.
test('reduced motion: no transition or fade is left, and the busy spinner still turns', async ({ browser }) => {
  const ctx = await browser.newContext({ reducedMotion: 'reduce' })
  const page = await ctx.newPage()
  const moving = () => page.evaluate(() => {
    const ms = (value: string) => Math.max(...value.split(',').map((part) => (part.trim().endsWith('ms') ? parseFloat(part) : parseFloat(part) * 1000)))
    const found: string[] = []
    for (const element of document.querySelectorAll('*')) {
      const style = getComputedStyle(element)
      const spinner = element.classList.contains('animate-spin')
      if (ms(style.transitionDuration) > 1) found.push(`transition on ${element.tagName.toLowerCase()}.${String(element.getAttribute('class')).slice(0, 60)}`)
      if (style.animationName !== 'none' && !spinner && ms(style.animationDuration) > 1) found.push(`animation ${style.animationName} on ${element.tagName.toLowerCase()}`)
    }
    return [...new Set(found)]
  })
  await visit(page, '/dlq')
  await page.locator('tbody tr').first().waitFor()
  expect(await moving()).toEqual([])
  // An overlay: the confirmation of a purge.
  await page.getByRole('checkbox', { name: /^Select (?!all)/ }).first().click()
  await page.getByRole('button', { name: 'Purge', exact: true }).click()
  await expect(page.getByRole('alertdialog')).toBeVisible()
  expect(await moving()).toEqual([])
  await page.keyboard.press('Escape')
  // A spinner is the "busy" cue, so it runs; one that is decoration opts out. Two marks added to the page read the rule.
  const spin = (classes: string) => page.evaluate((names) => {
    const mark = document.body.appendChild(Object.assign(document.createElement('i'), { className: names }))
    const style = getComputedStyle(mark)
    const read = { name: style.animationName, duration: style.animationDuration, count: style.animationIterationCount }
    mark.remove()
    return read
  }, classes)
  expect(await spin('animate-spin')).toEqual({ name: 'spin', duration: '1s', count: 'infinite' })
  expect((await spin('animate-spin motion-reduce:animate-none')).name).toBe('none')
  await ctx.close()
})

test('mobile dlq with rows selected: bulk bar wraps and the confirm dialog fits', async ({ browser }) => {
  const ctx = await browser.newContext({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true })
  const page = await ctx.newPage()
  await visit(page, '/dlq')
  await page.getByRole('checkbox', { name: /^Select (?!all)/ }).first().click()
  await page.getByRole('button', { name: 'Purge', exact: true }).click()
  const box = await page.getByRole('alertdialog').boundingBox()
  expect(box!.x).toBeGreaterThanOrEqual(0)
  expect(box!.x + box!.width).toBeLessThanOrEqual(390)
  expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(390)
  await ctx.close()
})

test('graph chrome follows the theme (minimap is not white)', async ({ page }) => {
  await visit(page, '/workflows?tab=runs')
  await page.locator('tbody tr').filter({ has: page.locator('a') }).first().click()
  const minimap = page.locator('.vue-flow__minimap')
  await expect(minimap).toBeVisible()
  const bg = await minimap.evaluate((el) => getComputedStyle(el).backgroundColor)
  expect(bg).not.toBe('rgb(255, 255, 255)')
})

test('server settings: locked values, a live save, and a restart for the rest', async ({ page }) => {
  await visit(page, '/settings')
  const tab = (name: string) => page.getByRole('tab', { name })
  // An admin lands on Connections, the first of the server's groups, without asking for it; no Licence tab exists.
  await expect(tab('Connections')).toHaveAttribute('aria-selected', 'true')
  await expect(page.getByTestId('settings-group-connections')).toBeVisible()
  await expect(page).not.toHaveURL(/tab=/)
  await expect(tab('Licence')).toHaveCount(0)
  await expect(page.getByRole('tab').first()).toHaveText('Connections')
  // One category at a time, chosen on the left; nothing the server does not manage is listed.
  await expect(page.getByTestId('settings-group-mail')).toBeHidden()
  await expect(page.getByTestId('worker-join-card')).toHaveCount(0)
  await expect(page.getByText('Server capabilities')).toHaveCount(0)
  await expect(page.getByTestId('setting-PORT')).toHaveCount(0)
  await tab('Access').click()
  await expect(page).toHaveURL(/tab=access/)
  await tab('Connections').click()
  await expect(tab('Connections')).toHaveAttribute('aria-selected', 'true')
  await expect(page).toHaveURL(/tab=connections/)
  await expect(page.getByTestId('settings-group-access')).toBeHidden()
  await expect(page.getByTestId('setting-REDIS_HOST').getByText('set by environment')).toBeVisible()
  await expect(page.getByTestId('setting-DATABASE_URL').getByText('set', { exact: true })).toBeVisible()

  const mail = page.getByTestId('settings-group-mail')
  await tab('Mail').click()
  await mail.getByLabel('SMTP port').fill('2525')
  // What is typed in one category survives a visit to another, and its tab says so.
  await expect(page.getByTestId('settings-unsaved-mail')).toBeVisible()
  await tab('Alerts').click()
  await expect(mail).toBeHidden()
  await tab('Mail').click()
  await expect(mail.getByLabel('SMTP port')).toHaveValue('2525')
  await mail.getByRole('button', { name: 'Save' }).click()
  await expect(page.getByText('Saved; it applies within seconds.')).toBeVisible()
  await expect(page.getByTestId('restart-banner')).toBeHidden()

  await expect(page.getByTestId('settings-unsaved-mail')).toHaveCount(0)
  const access = page.getByTestId('settings-group-access')
  await tab('Access').click()
  await access.getByLabel('Session lifetime (minutes)').fill('2')
  await access.getByRole('button', { name: 'Save' }).click()
  await expect(access.getByText('JOOBQUI_SESSION_TTL_MINUTES must be from 5 to 1440')).toBeVisible()
  await access.getByLabel('Session lifetime (minutes)').fill('120')
  await access.getByRole('button', { name: 'Save' }).click()
  const banner = page.getByTestId('restart-banner')
  await expect(banner).toContainText('Session lifetime (minutes)')
  await banner.getByRole('button', { name: 'Restart' }).click()
  await page.getByRole('alertdialog').getByRole('button', { name: 'Restart' }).click()
  await expect(banner).toBeHidden({ timeout: 10_000 })

  await tab('Connections').click()
  await page.getByTestId('settings-group-connections').getByRole('button', { name: 'Test PostgreSQL' }).click()
  await expect(page.getByTestId('test-postgres')).toContainText('Connected to PostgreSQL')

  // Audit streaming is an ordinary group: both fields are open, with no notice in their place.
  const audit = page.getByTestId('settings-group-audit')
  await tab('Audit streaming').click()
  await expect(page.getByTestId('audit-streaming-locked')).toHaveCount(0)
  await audit.getByLabel('SIEM address').fill('https://siem.example.test/ingest')
  await audit.getByRole('button', { name: 'Save' }).click()
  await expect(page.getByText('Saved; it applies within seconds.').last()).toBeVisible()
  await expect(audit.getByRole('button', { name: 'Save' })).toBeDisabled()
  await expect(audit.getByLabel('SIEM address')).toHaveValue('https://siem.example.test/ingest')
})

test('setup: the code, then the public address with the connections, and nothing else to connect', async ({ page }) => {
  await visit(page, '/setup')
  await page.getByLabel('Setup code').fill('ABCD1234EFGH')
  await page.getByRole('button', { name: 'Continue' }).click()
  // The public address is always asked for, prefilled with the address the page was opened at.
  await expect(page.getByLabel('Public address')).toHaveValue(new URL(page.url()).origin)
  await expect(page.getByLabel('Public address')).toBeEnabled()
  await expect(page.getByLabel('PostgreSQL URL')).toBeVisible()
  await expect(page.getByRole('button', { name: 'Test connections' })).toBeVisible()
  await expect(page.getByRole('button', { name: 'Save and start' })).toBeEnabled()
  await expect(page.getByRole('button', { name: /Sign in with JoobQ|Get a new code/ })).toHaveCount(0)
  await expect(page.getByTestId('device-code')).toHaveCount(0)
  await expect(page.getByTestId('trial-note')).toHaveCount(0)
})

test('sign-in: the password form at once, with no other sign-in offered by default', async ({ page }) => {
  await visit(page, '/login')
  await expect(page.getByLabel('Username')).toBeVisible()
  await expect(page.getByLabel('Password')).toBeVisible()
  await expect(page.getByRole('button', { name: 'Sign in', exact: true })).toBeEnabled()
  await expect(page.getByText(/Sign in with/)).toHaveCount(0)
  await expect(page.getByLabel('Checking sign-in policy')).toHaveCount(0)
})

test('worker join tokens: the token once with a ready command, then revoked', async ({ page }) => {
  await visit(page, '/settings')
  await page.getByRole('tab', { name: 'Workers' }).click()
  const card = page.getByTestId('worker-join-card')
  await expect(card.getByText('edge-eu-1')).toBeVisible()
  await card.getByLabel('Name').fill('edge-us-2')
  await card.getByLabel('Expires in (days)').fill('30')
  await card.getByRole('button', { name: 'Create join token' }).click()
  const dialog = page.getByRole('dialog')
  await expect(dialog.getByTestId('new-join-token')).toHaveText(/^jq_join_[0-9a-f]{64}$/)
  await expect(dialog.getByTestId('join-command')).toContainText('JOOBQUI_URL=https://jobs.example.com')
  await expect(dialog.getByTestId('join-command')).toContainText('--worker')
  const secret = (await dialog.getByTestId('new-join-token').textContent())!
  await dialog.getByRole('button', { name: 'Done' }).click()
  await expect(page.getByText(secret)).toHaveCount(0) // shown once
  const row = card.locator('tr', { hasText: 'edge-us-2' })
  await expect(row.getByText(`jq_join_${secret.slice(8, 12)}…`)).toBeVisible()
  await row.getByRole('button', { name: 'Revoke' }).click()
  await page.getByRole('alertdialog').getByRole('button', { name: 'Revoke' }).click()
  await expect(row.getByText('revoked')).toBeVisible()
})
