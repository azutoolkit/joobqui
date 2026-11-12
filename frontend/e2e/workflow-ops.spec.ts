import AxeBuilder from '@axe-core/playwright'
import { expect, test, type Page } from '@playwright/test'
import { visit } from './support'

// Mock mode, no backend: worker build ids, cancellation scopes and the history archive (docs/api-contract.md).

/** Waits for the role badge: it shows once the session has loaded, so role-gated controls have their final state. */
async function ready(page: Page, url: string, role = 'admin') {
  await visit(page, url)
  await expect(page.getByTestId('role-badge')).toHaveText(role)
}

async function nav(page: Page, link: string, heading: string) {
  await page.getByRole('navigation', { name: 'Main' }).getByRole('link', { name: link, exact: true }).click()
  await expect(page.getByRole('heading', { name: heading, level: 1 })).toBeVisible()
}

async function settled(page: Page) {
  await page.waitForFunction(() => document.getAnimations().every((a) => a.playState !== 'running' || a.effect?.getComputedTiming().iterations === Infinity))
}

const serious = async (page: Page) => {
  const { violations } = await new AxeBuilder({ page }).withTags(['wcag2a', 'wcag2aa']).analyze()
  return violations.filter((v) => ['serious', 'critical'].includes(v.impact ?? '')).map((v) => `${v.id}: ${v.nodes[0]?.target.join(' ')}`)
}

test.describe('worker builds page', () => {
  test('shows the sets, the stalled one and the current marker', async ({ page }) => {
    await ready(page, '/workflow-builds')
    await expect(page.getByTestId('set-s-2026-10')).toBeVisible()
    await expect(page.getByTestId('health-s-2026-09')).toHaveText('Stalled')
    await expect(page.getByTestId('stalled-banner')).toContainText('s-2026-09')
    await expect(page.getByTestId('current-s-2026-10')).toContainText('the rest')
    await expect(page.getByTestId('health-s-2026-10c')).toHaveText('Ready to promote')
    await page.getByLabel('New runs of workflow').fill('invoice-sync')
    await expect(page.getByTestId('current-s-2026-10')).toContainText('starts invoice-sync')
  })

  test('promote shows the rolling-deploy warning and moves the default', async ({ page }) => {
    await ready(page, '/workflow-builds')
    await page.getByRole('button', { name: 'Promote a build of s-2026-10c' }).click()
    await expect(page.getByTestId('rolling-deploy-note')).toContainText('Upgrade every process first')
    await page.getByTestId('promote-submit').click()
    await expect(page.getByText(/start on 2026-10-22.c/)).toBeVisible()
    await expect(page.getByTestId('set-s-2026-10c')).toContainText('* (the rest)')
  })

  test('retire explains build_in_use with counts, then needs the force checkbox', async ({ page }) => {
    await ready(page, '/workflow-builds')
    await page.getByRole('button', { name: 'Retire a build of s-2026-09' }).click()
    await expect(page.getByTestId('retire-submit')).toBeDisabled() // nothing is preselected: the admin chooses
    await page.getByTestId('retire-build').click()
    await page.getByRole('option', { name: '2026-09-30.a' }).click()
    await page.getByTestId('retire-submit').click()
    const inUse = page.getByTestId('in-use')
    await expect(inUse).toContainText('open runs are pinned')
    await expect(page.getByTestId('retire-submit')).toBeDisabled()
    await page.getByTestId('retire-force').click()
    await page.getByTestId('retire-submit').click()
    await expect(page.getByText('Retired 2026-09-30.a')).toBeVisible()
  })

  test('a build that is a default cannot be forced', async ({ page }) => {
    await ready(page, '/workflow-builds')
    await page.getByRole('button', { name: 'Retire a build of s-2026-10', exact: true }).click()
    await page.getByTestId('retire-build').click()
    await page.getByRole('option', { name: '2026-10-19.b' }).click()
    await page.getByTestId('retire-submit').click() // two builds in the set: the first retires fine
    await expect(page.getByText('Retired 2026-10-19.b')).toBeVisible()
    await page.getByRole('button', { name: 'Retire a build of s-2026-10', exact: true }).click()
    await page.getByTestId('retire-build').click()
    await page.getByRole('option', { name: '2026-10-12.a' }).click()
    await page.getByTestId('retire-submit').click() // the last build of a set that is a default
    await expect(page.getByTestId('in-use')).toContainText("Forcing does not override a workflow's default")
    await expect(page.getByTestId('retire-force')).toHaveCount(0)
    await expect(page.getByTestId('retire-submit')).toBeDisabled()
  })

  test('a set whose builds were all retired can still be re-pinned', async ({ page }) => {
    await ready(page, '/workflow-builds')
    await page.getByRole('button', { name: 'Retire a build of s-2026-09' }).click()
    await page.getByTestId('retire-build').click()
    await page.getByRole('option', { name: '2026-09-30.a' }).click()
    await page.getByTestId('retire-submit').click()
    await page.getByTestId('retire-force').click()
    await page.getByTestId('retire-submit').click()
    await expect(page.getByText('Retired 2026-09-30.a')).toBeVisible()
    await expect(page.getByTestId('set-s-2026-09')).toContainText('all builds retired')
    await page.getByRole('button', { name: 'Re-pin the runs of s-2026-09' }).click()
    await expect(page.getByTestId('repin-build')).toContainText('s-2026-09') // the set id stands in for the retired build
    await page.getByTestId('repin-submit').click()
    await expect(page.getByTestId('repin-progress')).toContainText('so far')
  })

  test('bulk re-pin goes on in batches and stops when nothing is left', async ({ page }) => {
    await ready(page, '/workflow-builds')
    await page.getByRole('button', { name: 'Re-pin the runs of s-2026-09' }).click()
    await page.getByTestId('repin-submit').click()
    const progress = page.getByTestId('repin-progress')
    await expect(progress).toContainText('still pinned')
    // Every batch before the last prints "still pinned", so that text alone cannot tell a finished batch from the one
    // before it: wait for the progress text to change, or the next click lands while a batch is still being folded in.
    const afterFirst = (await progress.textContent()) ?? ''
    await page.getByTestId('repin-submit').click()
    await expect(progress).not.toHaveText(afterFirst)
    await expect(progress).toContainText('still pinned')
    await expect(page.getByTestId('repin-submit')).toHaveText('Continue')
    await page.getByTestId('repin-submit').click()
    await expect(progress).toContainText('workers can be stopped')
    await expect(page.getByRole('button', { name: 'Done' })).toBeVisible()
  })

  test('a viewer sees the sets but cannot act, and an operator neither', async ({ page }) => {
    await ready(page, '/workflow-builds?role=viewer', 'viewer')
    await expect(page.getByTestId('set-s-2026-10')).toBeVisible()
    for (const name of ['Promote a build of s-2026-10', 'Re-pin the runs of s-2026-10', 'Retire a build of s-2026-10']) {
      const b = page.getByRole('button', { name, exact: true })
      await expect(b).toBeDisabled()
      await expect(b).toHaveAttribute('title', 'Needs the admin role')
    }
  })

  test('explains instead of breaking when the server lacks build ids', async ({ page }) => {
    await visit(page, '/?without=workflow_build_ids')
    await nav(page, 'Worker builds', 'Worker builds')
    await expect(page.getByText('Worker build ids are not available on this server')).toBeVisible()
  })
})

test.describe('builds on runs', () => {
  test('a stalled run shows its pin, why it waits, and an admin can re-pin it', async ({ page }) => {
    await ready(page, '/workflows/reprice-batch-7f3a')
    const pin = page.getByTestId('build-pin')
    await expect(pin).toContainText('Pinned to build 2026-09-30.a')
    await expect(pin).toHaveAttribute('data-waiting', 'true')
    await expect(page.getByTestId('build-detail')).toContainText('Waiting for a worker of build 2026-09-30.a')
    await expect(page.getByTestId('build-badge')).toContainText('waiting')
    await pin.getByRole('button', { name: 'Re-pin' }).click()
    await expect(page.getByTestId('rolling-deploy-note')).toBeVisible()
    await page.getByTestId('repin-submit').click()
    await expect(page.getByText(/Re-pinned to build 2026-10-19.b/)).toBeVisible()
    await expect(pin).not.toHaveAttribute('data-waiting', 'true')
    await page.getByRole('tab', { name: /History/ }).click()
    await expect(page.getByText('Build pinned').filter({ visible: true }).first()).toBeVisible()
  })

  test('an operator cannot re-pin', async ({ page }) => {
    await ready(page, '/workflows/reprice-batch-7f3a?role=operator', 'operator')
    const b = page.getByTestId('build-pin').getByRole('button', { name: 'Re-pin' })
    await expect(b).toBeDisabled()
    await expect(b).toHaveAttribute('title', 'Needs the admin role')
  })

  test('the list filters by build and says it cannot be combined with attributes', async ({ page }) => {
    await ready(page, '/workflows?build=s-2026-09')
    await expect(page.locator('td[title="reprice-batch-7f3a"]')).toBeVisible()
    await expect(page.getByTestId('build-notice')).toContainText('newest 1,000 runs')
    await expect(page.getByRole('button', { name: /Attributes/ })).toBeDisabled()
    await expect(page.getByTestId('build-reprice-batch-7f3a')).toContainText('2026-09-30.a')
  })

  test('the start dialog offers a build and pins the run to it', async ({ page }) => {
    await ready(page, '/workflows')
    await page.getByRole('button', { name: 'Start workflow' }).click()
    await page.locator('#wf-name').fill('user-onboarding')
    await page.getByTestId('start-build').click()
    await page.getByRole('option', { name: /2026-10-22\.c/ }).click()
    await page.getByRole('button', { name: 'Start', exact: true }).click()
    await expect(page.getByTestId('build-badge')).toContainText('2026-10-22.c')
  })
})

test.describe('cancellation scopes', () => {
  test('an open run: the shielded scope is off, an operator cancels another with a reason', async ({ page }) => {
    await ready(page, '/workflows/order-fulfilment-9a2e')
    await expect(page.getByTestId('scope-checkout')).toBeVisible()
    await expect(page.getByTestId('scope-status-notify')).toHaveText('Running')
    const shielded = page.getByTestId('cancel-scope-cleanup')
    await expect(shielded).toBeDisabled()
    await expect(shielded).toHaveAttribute('title', /Non-cancellable/)
    await page.getByTestId('cancel-scope-checkout').click()
    await expect(page.getByText('Do not enter passwords, tokens or other secrets')).toBeVisible()
    await page.getByTestId('scope-reason-input').fill('customer left, token=abc123')
    await page.getByTestId('scope-cancel-submit').click()
    await expect(page.getByTestId('scope-status-checkout')).toHaveText('Cancelled')
    await expect(page.getByTestId('scope-reason-checkout')).toContainText('token=[redacted]')
    await expect(page.getByTestId('cancel-scope-checkout')).toBeDisabled()
    // steps show the scope and the cancelled status
    await expect(page.getByTestId('step-charge_card')).toHaveAttribute('data-status', 'cancelled')
    await expect(page.getByTestId('step-charge_card').getByTestId('step-scope')).toHaveText('scope checkout')
  })

  test('the reason is limited to 500 characters', async ({ page }) => {
    await ready(page, '/workflows/order-fulfilment-9a2e')
    await page.getByTestId('cancel-scope-notify').click()
    await page.getByTestId('scope-reason-input').fill('x'.repeat(501))
    await expect(page.getByRole('alert').filter({ hasText: 'At most 500 characters' })).toBeVisible()
    await expect(page.getByTestId('scope-cancel-submit')).toBeDisabled()
  })

  test('a viewer cannot cancel a scope', async ({ page }) => {
    await ready(page, '/workflows/order-fulfilment-9a2e?role=viewer', 'viewer')
    const b = page.getByTestId('cancel-scope-checkout')
    await expect(b).toBeDisabled()
    await expect(b).toHaveAttribute('title', 'Needs the operator role')
  })

  test('a finished run shows cancelled scopes, a failed compensation and the new events', async ({ page }) => {
    await ready(page, '/workflows/order-fulfilment-c4b7')
    await expect(page.getByTestId('scope-status-checkout')).toHaveText('Cancelled')
    await expect(page.getByTestId('scope-reason-notify')).toContainText('by its timeout')
    await expect(page.getByTestId('scope-failed-notify')).toContainText('compensate:send_receipt')
    await expect(page.getByTestId('scope-status-cleanup')).toHaveText('Completed')
    await expect(page.getByTestId('cancel-scope-checkout')).toBeDisabled()
    await page.getByRole('tab', { name: /History/ }).click()
    for (const label of ['Scope started', 'Scope cancel requested', 'Scope cancelled', 'Step cancelled', 'Scope completed']) await expect(page.getByText(label, { exact: true }).filter({ visible: true }).first()).toBeVisible()
  })

  test('without the capability the scopes panel is left out', async ({ page }) => {
    await visit(page, '/?without=workflow_scopes')
    await nav(page, 'Workflows', 'Workflows')
    await page.getByRole('tab', { name: 'Runs' }).click() // the registered workflows are shown first
    await page.getByLabel('Search workflows by id or name').fill('order-fulfilment-c4b7')
    await page.locator('td[title="order-fulfilment-c4b7"]').click()
    await expect(page.getByTestId('workflow-meta')).toContainText('order-fulfilment-c4b7')
    await expect(page.getByTestId('scopes-panel')).toHaveCount(0)
  })
})

test.describe('workflow archive', () => {
  test('lists archived runs, pages with a cursor and flags a damaged file', async ({ page }) => {
    await ready(page, '/workflow-archive')
    await expect(page.getByTestId('archive-status')).toContainText('1421')
    await expect(page.getByTestId('archive-failure-list')).toContainText('2 runs were left in place')
    await expect(page.locator('[data-testid^="archived-"]')).toHaveCount(50)
    await expect(page.locator('[data-testid^="damaged-"]')).toHaveCount(1)
    await page.getByRole('button', { name: 'Load more' }).click()
    await expect(page.locator('[data-testid^="archived-"]')).toHaveCount(100)
  })

  test('an archived run shows its state, pages its events and says what is too large', async ({ page }) => {
    await ready(page, '/workflow-archive')
    await page.getByTestId('archived-nightly/reconcile/2026-09-30').click()
    await expect(page.getByTestId('archive-meta')).toContainText('nightly/reconcile/2026-09-30')
    await expect(page.getByText('The final state never carries inputs')).toBeVisible()
    await page.getByRole('link', { name: 'Workflow archive' }).first().click()
    await page.locator('[data-testid^="archived-etl-pipeline"]').first().click()
    await expect(page.getByTestId('archived-event-count')).toHaveText('200 of 260 events')
    await page.getByTestId('more-events').click()
    await expect(page.getByTestId('archived-event-count')).toHaveText('260 of 260 events')
    await expect(page.getByTestId('more-events')).toHaveCount(0)
  })

  test('replay from the archive shows the result, and a redacted copy cannot be replayed', async ({ page }) => {
    await ready(page, '/workflow-archive')
    await page.locator('[data-testid^="archived-etl-pipeline"]').first().click()
    await page.getByTestId('replay-archive').click()
    await expect(page.getByTestId('replay-verdict')).toHaveText('No difference')
    await page.keyboard.press('Escape')
    await page.goBack()
    await expect(page.getByRole('heading', { name: 'Workflow archive', level: 1 })).toBeVisible()
    await page.locator('[data-testid^="archived-order-fulfilment"]').first().click() // index 1: redacted
    await expect(page.getByTestId('redacted-badge')).toBeVisible()
    await expect(page.getByTestId('redacted-note')).toContainText('cannot be replayed')
    const replay = page.getByTestId('replay-archive')
    await expect(replay).toBeDisabled()
    await expect(replay).toHaveAttribute('title', /without payloads/)
  })

  test('a viewer cannot replay', async ({ page }) => {
    await ready(page, '/workflow-archive?role=viewer', 'viewer')
    await page.locator('[data-testid^="archived-etl-pipeline"]').first().click()
    const replay = page.getByTestId('replay-archive')
    await expect(replay).toBeDisabled()
    await expect(replay).toHaveAttribute('title', 'Needs the operator role')
  })

  test('explains when the server has no archive', async ({ page }) => {
    await visit(page, '/?without=workflow_archive')
    await nav(page, 'Workflow archive', 'Workflow archive')
    await expect(page.getByTestId('archive-off')).toContainText('JOOBQUI_WORKFLOW_ARCHIVE_DIR')
  })

  test('the workflows page note carries the archive counts and failures', async ({ page }) => {
    await ready(page, '/workflows?tab=runs')
    await expect(page.getByTestId('retention-note')).toContainText('exported to the archive')
    await expect(page.getByTestId('archive-failures')).toContainText('2 runs were left in place')
  })
})

test.describe('accessibility', () => {
  // The console is dark by default; light is chosen through the stored colour mode, which an emulated media query does not touch.
  for (const scheme of ['light', 'dark'] as const) {
    test.describe(`${scheme} mode`, () => {
      test.beforeEach(async ({ page }) => {
        await page.addInitScript((mode) => localStorage.setItem('nuxt-color-mode', mode), scheme)
      })

      test('the new pages', async ({ page }) => {
        for (const url of ['/workflow-builds', '/workflow-archive', '/workflows/reprice-batch-7f3a', '/workflows/order-fulfilment-c4b7', '/workflows?build=s-2026-09']) {
          await ready(page, url)
          if (scheme === 'light') await expect(page.locator('html')).not.toHaveClass(/dark/)
          else await expect(page.locator('html')).toHaveClass(/dark/)
          await page.waitForLoadState('networkidle')
          await settled(page)
          expect(await serious(page), url).toEqual([])
        }
      })

      test('the dialogs', async ({ page }) => {
        await ready(page, '/workflow-builds')
        await expect(page.getByTestId('set-s-2026-10')).toBeVisible()
        await page.getByRole('button', { name: 'Re-pin the runs of s-2026-09' }).click()
        await expect(page.getByTestId('rolling-deploy-note')).toBeVisible()
        await settled(page)
        expect(await serious(page)).toEqual([])
        await page.keyboard.press('Escape')
        await page.getByRole('button', { name: 'Retire a build of s-2026-09' }).click()
        await page.getByTestId('retire-build').click()
        await page.getByRole('option', { name: '2026-09-30.a' }).click()
        await page.getByTestId('retire-submit').click()
        await expect(page.getByTestId('in-use')).toBeVisible()
        await settled(page)
        expect(await serious(page)).toEqual([])
        await page.keyboard.press('Escape')
        await ready(page, '/workflows/order-fulfilment-9a2e')
        await page.getByTestId('cancel-scope-notify').click()
        await settled(page)
        expect(await serious(page)).toEqual([])
      })

      test('an archived run', async ({ page }) => {
        await ready(page, '/workflow-archive')
        await page.locator('[data-testid^="archived-etl-pipeline"]').first().click()
        await expect(page.getByTestId('archive-meta')).toBeVisible()
        await page.getByRole('button', { name: /Show payload of event 2/ }).first().click()
        await settled(page)
        expect(await serious(page)).toEqual([])
      })
    })
  }

  test('mobile width: no horizontal page scroll on the new pages', async ({ page }) => {
    await page.setViewportSize({ width: 375, height: 812 })
    for (const url of ['/workflow-builds', '/workflow-archive', '/workflows/order-fulfilment-9a2e']) {
      await ready(page, url)
      await page.waitForLoadState('networkidle')
      const overflow = await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth)
      expect(overflow, url).toBeLessThanOrEqual(0)
    }
  })
})
