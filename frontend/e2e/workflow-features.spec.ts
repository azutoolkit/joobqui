import AxeBuilder from '@axe-core/playwright'
import { expect, test, type Page } from '@playwright/test'

// Mock mode, no backend: search attributes, run chains, replay/migrate, updates and workflow schedules (see docs/api-contract.md).
// The tests that carry `?without=`, `?role=` or `?scheduler=` open the page by client navigation after hydration (see `load`),
// because a click before hydration is a full page load that drops them. A hard load itself is covered by "a hard load" below.

/** Opens a URL and waits until the app is hydrated: a click before that is a full page load, which would also drop the mock's `?without=` and `?role=`. */
async function load(page: Page, url: string) {
  await page.goto(url)
  await page.waitForFunction(() => (window as unknown as { useNuxtApp?: () => { isHydrating: boolean } }).useNuxtApp?.().isHydrating === false)
}

/** Waits until nothing is animating (dialogs fade in; a contrast check mid-fade reads blended colours). */
async function settled(page: Page) {
  await page.waitForFunction(() => document.getAnimations().every((a) => a.playState !== 'running' || a.effect?.getComputedTiming().iterations === Infinity))
}

async function goTo(page: Page, link: string, heading: string, start = '/') {
  await load(page, start)
  await page.getByRole('navigation', { name: 'Main' }).getByRole('link', { name: link, exact: true }).click()
  await expect(page.getByRole('heading', { name: heading, level: 1 })).toBeVisible()
}

/** Opens a run from the list (found by its id), so the page is reached by client navigation. */
async function openRun(page: Page, id: string, start = '/') {
  await goTo(page, 'Workflows', 'Workflows', start)
  await page.getByRole('tab', { name: 'Runs' }).click() // the registered workflows are shown first
  await page.getByLabel('Search workflows by id or name').fill(id)
  await page.locator(`td[title="${id}"]`).click()
  await expect(page.getByTestId('workflow-meta')).toContainText(id)
}

test.describe('a hard load', () => {
  test('shows role-gated controls enabled for an admin once hydrated', async ({ page }) => {
    await load(page, '/workflow-schedules')
    await expect(page.getByRole('button', { name: 'New schedule' })).toBeEnabled()
    await expect(page.getByRole('button', { name: 'Pause nightly-reconcile' })).toBeEnabled()
    await load(page, '/workflows')
    await expect(page.getByRole('button', { name: 'Start workflow' })).toBeEnabled()
    await expect(page.getByTestId('role-badge')).toHaveText('admin')
  })

  test('keeps them disabled for a viewer', async ({ page }) => {
    await load(page, '/workflows?role=viewer')
    await expect(page.getByRole('button', { name: 'Start workflow' })).toBeDisabled()
  })
})

test.describe('search attributes', () => {
  test('the list shows attributes and filters by conditions kept in the URL', async ({ page }) => {
    await load(page, '/workflows?prefix=customer:acme')
    await expect(page.getByTestId('matched-notice')).toContainText(/runs? match/)
    await expect(page.getByTestId('applied-filters')).toContainText('customer starts with acme')
    const chips = page.getByTestId('attribute-chips')
    await expect(chips.first()).toBeVisible()
    for (const text of await page.locator('tbody tr [data-testid=attribute-chips]').allTextContents()) expect(text).toMatch(/customer\s*acme/)

    await page.getByRole('button', { name: 'Remove filter customer starts with acme' }).click()
    await expect(page).not.toHaveURL(/prefix=/)
    await expect(page.getByTestId('applied-filters')).toHaveCount(0)
  })

  test('a condition that cannot be sent is flagged, not shown as applied, and turns bulk selection off', async ({ page }) => {
    await load(page, '/workflows?eq=ghost:1&eq=api_token:x')
    await expect(page.getByTestId('invalid-conditions')).toContainText('2 conditions cannot be applied')
    await expect(page.getByTestId('applied-filters').locator('[data-invalid=true]')).toHaveCount(2)
    await expect(page.getByTestId('matched-notice')).toHaveCount(0)
    await expect(page.locator('tbody tr').first()).toBeVisible()
    await expect(page.getByRole('checkbox', { name: 'Select all loaded workflows' })).toBeDisabled()
    await page.getByRole('button', { name: 'Remove filter ghost = 1' }).click()
    await page.getByRole('button', { name: 'Remove filter api_token = x' }).click()
    await expect(page.getByTestId('invalid-conditions')).toHaveCount(0)
    await expect(page.getByRole('checkbox', { name: 'Select all loaded workflows' })).toBeEnabled()
  })

  test('the builder follows the attribute type and refuses a bad value', async ({ page }) => {
    await load(page, '/workflows?tab=runs')
    await page.getByRole('button', { name: /Attributes/ }).click()
    await page.getByRole('button', { name: 'Add condition' }).click()
    await page.getByRole('combobox', { name: 'Attribute of condition 1' }).click()
    await page.getByRole('option', { name: /^priority/ }).click()
    await page.getByLabel('Value of condition 1').fill('high')
    await page.getByRole('button', { name: 'Apply', exact: true }).click()
    await expect(page.getByRole('alert').filter({ hasText: 'whole number' })).toBeVisible()
    await page.getByLabel('Value of condition 1').fill('3')
    await page.getByRole('button', { name: 'Apply', exact: true }).click()
    await expect(page).toHaveURL(/eq=priority%3A3|eq=priority:3/)
    await expect(page.getByTestId('applied-filters')).toContainText('priority = 3')
  })

  test('a workflow can be started with search attributes', async ({ page }) => {
    await goTo(page, 'Workflows', 'Workflows')
    await page.getByRole('button', { name: 'Start workflow' }).click()
    const dialog = page.getByRole('dialog')
    await dialog.getByLabel('Name', { exact: true }).fill('user-onboarding')
    await dialog.getByRole('button', { name: 'Add attribute' }).click()
    await dialog.getByLabel(/^Value of /).fill('newco')
    await dialog.getByRole('button', { name: 'Start', exact: true }).click()
    await expect(page.getByTestId('attributes-panel')).toContainText('newco')
  })

  test('encrypted values are chips with no text, in attributes and in payloads', async ({ page }) => {
    await page.goto('/workflows/invoice-sync--r3')
    const panel = page.getByTestId('attributes-panel')
    await expect(panel).toBeVisible()
    const chip = panel.getByTestId('encrypted-chip').first()
    await expect(chip).toHaveAttribute('aria-label', /encrypted value/)
    expect(await chip.textContent()).toBe('')
    await page.getByRole('tab', { name: 'Payloads' }).click()
    await expect(page.getByTestId('payload-input').getByTestId('encrypted-chip')).toBeVisible()
  })
})

test.describe('runs of a chain', () => {
  test('shows run n of m and walks the chain', async ({ page }) => {
    await load(page, '/workflows/invoice-sync--r2')
    await expect(page.getByTestId('run-position')).toHaveText('Run 2 of 3')
    await page.getByRole('link', { name: /Next run/ }).click()
    await expect(page).toHaveURL(/invoice-sync--r3/)
    await expect(page.getByTestId('run-position')).toHaveText('Run 3 of 3')
    await page.getByRole('link', { name: /Previous run/ }).click()
    await expect(page).toHaveURL(/invoice-sync--r2/)
    await expect(page.getByText('This run closed by continuing as a new run.')).toBeVisible()
  })

  test('terminate on a continued run says it acts on the chain’s open run, and does', async ({ page }) => {
    await openRun(page, 'invoice-sync--r2')
    const terminate = page.getByRole('button', { name: 'Terminate' })
    await expect(terminate).toBeEnabled()
    await expect(terminate).toHaveAttribute('title', /acts on its open run, invoice-sync--r3/)
    await terminate.click()
    await expect(page.getByRole('alertdialog')).toContainText('acts on its open run, invoice-sync--r3')
    await page.getByRole('alertdialog').getByRole('button', { name: 'Terminate' }).click()
    await page.getByRole('link', { name: /Next run/ }).click()
    await expect(page.getByTestId('workflow-meta')).toContainText('invoice-sync--r3')
    await expect(page.getByText('Terminated').first()).toBeVisible()
  })

  test('a continued run cannot be re-driven', async ({ page }) => {
    await openRun(page, 'invoice-sync--r2')
    await expect(page.getByRole('button', { name: 'Re-drive' })).toHaveCount(0)
  })

  test('the status filter has continued as new', async ({ page }) => {
    await page.goto('/workflows?status=continued_as_new')
    await expect(page.locator('tbody tr a').first()).toBeVisible()
    for (const s of await page.locator('tbody tr td:nth-child(2)').allTextContents()) expect(s).toMatch(/Continued As New/)
  })
})

test.describe('replay, migrate and updates', () => {
  test('replay shows the divergence with index, reason, recorded and expected', async ({ page }) => {
    await openRun(page, 'reprice-batch-7f3a')
    await page.getByRole('button', { name: 'Replay' }).click()
    await expect(page.getByTestId('replay-verdict')).toHaveText('Divergence found')
    const d = page.getByTestId('divergence')
    await expect(d).toContainText('#7')
    await expect(d).toContainText('mismatch')
    await expect(page.getByTestId('divergence-reason')).toContainText('apply_discount')
    await expect(page.getByText('Recorded in the history')).toBeVisible()
    await expect(page.getByText('Expected by the code now')).toBeVisible()
  })

  test('migrate dry-runs first and forces only after a confirmation', async ({ page }) => {
    await openRun(page, 'reprice-batch-7f3a')
    await page.getByRole('button', { name: 'Migrate' }).click()
    await expect(page.getByTestId('force-panel')).toBeVisible()
    const force = page.getByRole('button', { name: 'Force migrate' })
    await expect(force).toBeDisabled()
    await page.getByRole('checkbox', { name: /I understand/ }).click()
    await expect(force).toBeEnabled()
    await force.click()
    await expect(page.getByTestId('migrate-done')).toBeVisible()
  })

  test('an update that is rejected shows the reason and the handler’s message', async ({ page }) => {
    await openRun(page, 'invoice-sync--r3')
    await page.getByRole('button', { name: 'Send update' }).click()
    await page.getByLabel('Update name').fill('set_priority')
    await page.getByLabel('Input (JSON, optional)').fill('{"priority": 9}')
    await page.getByRole('button', { name: 'Send update' }).last().click()
    const outcome = page.getByTestId('update-outcome')
    await expect(outcome).toHaveAttribute('data-status', 'rejected')
    await expect(page.getByTestId('update-message')).toContainText('priority must be a whole number from 1 to 5')
  })

  test('an update that takes longer than the wait is accepted, then polled to completion', async ({ page }) => {
    await openRun(page, 'invoice-sync--r3')
    await page.getByRole('button', { name: 'Send update' }).click()
    await page.getByLabel('Update name').fill('slow_recalc')
    await page.getByLabel('Wait up to (ms)').fill('300')
    await page.getByRole('button', { name: 'Send update' }).last().click()
    await expect(page.getByTestId('update-outcome')).toHaveAttribute('data-status', 'accepted')
    await expect(page.getByTestId('update-outcome')).toHaveAttribute('data-status', 'completed', { timeout: 15_000 })
  })

  test('continue as new moves to the next run of the chain', async ({ page }) => {
    await openRun(page, 'invoice-sync--r3')
    await page.getByRole('button', { name: 'Continue as new' }).click()
    await page.getByRole('dialog').getByRole('button', { name: 'Continue as new' }).click()
    await expect(page).toHaveURL(/invoice-sync--r4/)
    await expect(page.getByTestId('run-position')).toHaveText('Run 4 of 4')
  })
})

test.describe('workflow schedules', () => {
  test('lists schedules with the scheduler banner, and pauses and resumes one', async ({ page }) => {
    await goTo(page, 'Workflow schedules', 'Workflow schedules')
    await expect(page.getByTestId('scheduler-banner')).toHaveAttribute('data-tone', 'ok')
    const row = page.getByTestId('wschedule-nightly-reconcile')
    await expect(row).toContainText('Europe/Madrid')
    await expect(page.getByTestId('wstatus-nightly-reconcile')).toHaveText('active')
    await page.getByRole('button', { name: 'Pause nightly-reconcile' }).click()
    await expect(page.getByTestId('wstatus-nightly-reconcile')).toHaveText('paused')
    await page.getByRole('button', { name: 'Resume nightly-reconcile' }).click()
    await expect(page.getByTestId('wstatus-nightly-reconcile')).toHaveText('active')
  })

  test('says that schedules do not fire when no scheduler is alive', async ({ page }) => {
    await page.goto('/workflow-schedules?scheduler=down')
    const banner = page.getByTestId('scheduler-banner')
    await expect(banner).toHaveAttribute('data-tone', 'warning')
    await expect(banner).toContainText('schedules do not fire')
  })

  test('creates a schedule with the form, validating before it asks the server', async ({ page }) => {
    await goTo(page, 'Workflow schedules', 'Workflow schedules')
    await page.getByRole('button', { name: 'New schedule' }).click()
    await page.getByLabel('Id', { exact: true }).fill('hourly-sync')
    await page.getByLabel('Workflow', { exact: true }).fill('etl-pipeline')
    await page.getByLabel('Cron expression').fill('* *')
    await page.getByRole('button', { name: 'Create schedule' }).click()
    await expect(page.getByText('A cron expression has five fields')).toBeVisible()
    await page.getByLabel('Cron expression').fill('0 * * * *')
    await page.getByRole('button', { name: 'Create schedule' }).click()
    await expect(page.getByTestId('wschedule-hourly-sync')).toBeVisible()
  })

  test('trigger starts a run, delete asks first', async ({ page }) => {
    await goTo(page, 'Workflow schedules', 'Workflow schedules')
    await page.getByRole('button', { name: 'Trigger nightly-reconcile now' }).click()
    await page.getByRole('dialog').getByRole('button', { name: 'Trigger' }).click()
    await expect(page.getByText('Started a run of etl-pipeline')).toBeVisible()
    await page.getByRole('button', { name: 'Delete launch-promo' }).click()
    await expect(page.getByRole('alertdialog')).toContainText('cannot be undone')
    await page.getByRole('button', { name: 'Keep it' }).click()
    await expect(page.getByTestId('wschedule-launch-promo')).toBeVisible()
  })

  test('a viewer reads but cannot change anything', async ({ page }) => {
    await page.goto('/workflow-schedules?role=viewer')
    await expect(page.getByTestId('wschedule-nightly-reconcile')).toBeVisible()
    await expect(page.getByRole('button', { name: 'New schedule' })).toBeDisabled()
    await expect(page.getByRole('button', { name: 'Pause nightly-reconcile' })).toBeDisabled()
  })
})

test.describe('capability gating', () => {
  test('a server without workflow_schedules gets an explanation, not a broken page', async ({ page }) => {
    await page.goto('/workflow-schedules?without=workflow_schedules')
    await expect(page.getByText('Workflow schedules are not available on this server')).toBeVisible()
    await expect(page.getByTestId('scheduler-banner')).toHaveCount(0)
  })

  test('lifecycle actions without their capability are disabled and say so', async ({ page }) => {
    await openRun(page, 'invoice-sync--r3', '/?without=workflow_replay,workflow_updates')
    await expect(page.getByTestId('lifecycle-unsupported')).toContainText('workflow replay')
    await expect(page.getByRole('button', { name: 'Replay' })).toBeDisabled()
    await expect(page.getByRole('button', { name: 'Send update' })).toHaveAttribute('title', /does not report/)
    await expect(page.getByRole('tab', { name: /Updates/ })).toHaveCount(0)
  })

  test('without search_attributes the list has no attribute column or filter', async ({ page }) => {
    await page.goto('/workflows?tab=runs&without=search_attributes')
    await expect(page.locator('tbody tr a').first()).toBeVisible()
    await expect(page.getByRole('button', { name: /^Attributes/ })).toHaveCount(0)
    await expect(page.getByRole('columnheader', { name: 'Attributes' })).toHaveCount(0)
  })
})

test.describe('accessibility', () => {
  const serious = async (page: Page) => {
    const { violations } = await new AxeBuilder({ page }).withTags(['wcag2a', 'wcag2aa']).analyze()
    return violations.filter((v) => ['serious', 'critical'].includes(v.impact ?? '')).map((v) => `${v.id}: ${v.nodes[0]?.target.join(' ')}`)
  }

  test('the schedules page, its banner and its form', async ({ page }) => {
    await load(page, '/workflow-schedules?scheduler=down')
    await expect(page.getByTestId('wschedule-nightly-reconcile')).toBeVisible()
    expect(await serious(page)).toEqual([])
    await goTo(page, 'Workflow schedules', 'Workflow schedules', '/?scheduler=down')
    await page.getByRole('button', { name: 'New schedule' }).click()
    await expect(page.getByRole('dialog')).toBeVisible()
    await settled(page)
    expect(await serious(page)).toEqual([])
  })

  test('a run of a chain with its attributes, and the attribute filter builder', async ({ page }) => {
    await load(page, '/workflows/invoice-sync--r3')
    await expect(page.getByTestId('attributes-panel')).toBeVisible()
    await settled(page)
    expect(await serious(page)).toEqual([])
    await load(page, '/workflows?eq=customer:acme')
    // A link with conditions opens the builder by itself; clicking the toggle would close it (and which came first was a race).
    await expect(page.getByRole('button', { name: /Attributes/ })).toHaveAttribute('aria-expanded', 'true')
    await expect(page.getByTestId('attribute-filters')).toBeVisible()
    expect(await serious(page)).toEqual([])
  })

  test('light mode: schedules, a chain run and the filter builder', async ({ page }) => {
    await page.addInitScript(() => localStorage.setItem('nuxt-color-mode', 'light'))
    await load(page, '/workflow-schedules')
    await expect(page.locator('html')).not.toHaveClass(/dark/)
    await expect(page.getByTestId('wschedule-nightly-reconcile')).toBeVisible()
    expect(await serious(page)).toEqual([])
    await page.screenshot({ path: 'shots/light-workflow-schedules.png', fullPage: true })
    await load(page, '/workflows/invoice-sync--r3')
    await expect(page.getByTestId('attributes-panel')).toBeVisible()
    await settled(page)
    expect(await serious(page)).toEqual([])
    await page.screenshot({ path: 'shots/light-workflow-detail.png', fullPage: true })
    await load(page, '/workflows?eq=customer:acme')
    // A link with conditions opens the builder by itself; clicking the toggle would close it (and which came first was a race).
    await expect(page.getByRole('button', { name: /Attributes/ })).toHaveAttribute('aria-expanded', 'true')
    await expect(page.getByTestId('attribute-filters')).toBeVisible()
    expect(await serious(page)).toEqual([])
  })

  test('the replay result', async ({ page }) => {
    await openRun(page, 'reprice-batch-7f3a')
    await page.getByRole('button', { name: 'Replay' }).click()
    await expect(page.getByTestId('divergence')).toBeVisible()
    await settled(page)
    expect(await serious(page)).toEqual([])
  })
})
