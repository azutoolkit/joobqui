import AxeBuilder from '@axe-core/playwright'
import { expect, test, type Page } from '@playwright/test'
import { visit } from './support'

// Mock mode, no backend: the pages and states no other spec opens (a job, a queue, Security, Alerts, Schedules, Access,
// the setup page and the second-factor challenge), in both themes. axe finds no serious or critical violation (WCAG 2 A
// and AA), which includes the contrast of every state colour on its surface.

/** Waits for the role badge: it shows once the session has loaded, so role-gated controls have their final state. */
async function ready(page: Page, url: string) {
  await visit(page, url)
  await expect(page.getByTestId('role-badge')).toHaveText('admin')
}

/**
 * Waits until nothing is animating, and still is not a moment later: dialogs and toasts fade in, and a contrast check in
 * the middle of a fade reads blended colours.
 */
async function settled(page: Page) {
  await page.waitForFunction(() => {
    const idle = () => document.getAnimations().every((a) => a.playState !== 'running' || a.effect?.getComputedTiming().iterations === Infinity)
    return idle() && new Promise<boolean>((resolve) => setTimeout(() => resolve(idle()), 200))
  })
}

const serious = async (page: Page) => {
  await settled(page)
  const { violations } = await new AxeBuilder({ page }).withTags(['wcag2a', 'wcag2aa']).analyze()
  return violations.filter((v) => ['serious', 'critical'].includes(v.impact ?? '')).map((v) => `${v.id}: ${v.nodes[0]?.target.join(' ')}`)
}

// The console is dark by default; light is chosen through the stored colour mode, which an emulated media query does not touch.
for (const scheme of ['dark', 'light'] as const) {
  test.describe(`${scheme} mode`, () => {
    test.beforeEach(async ({ page }) => {
      await page.addInitScript((mode) => localStorage.setItem('nuxt-color-mode', mode), scheme)
    })

    /** The theme under test is really the one on the page. */
    const themed = async (page: Page) => {
      if (scheme === 'light') await expect(page.locator('html')).not.toHaveClass(/dark/)
      else await expect(page.locator('html')).toHaveClass(/dark/)
    }

    test('a job and its delete dialog', async ({ page }) => {
      // A delayed job stays where it is for minutes; a waiting one could run before its page opens.
      await ready(page, '/jobs?state=delayed')
      const label = await page.getByRole('checkbox', { name: /^Select [0-9a-f-]{36}$/ }).first().getAttribute('aria-label')
      const jid = label!.replace('Select ', '')
      await page.getByLabel('Job id').fill(jid)
      await page.getByRole('button', { name: 'Find' }).click()
      await expect(page.getByRole('heading', { name: `Job ${jid}`, level: 1 })).toBeVisible()
      await expect(page.getByText('Stored size')).toBeVisible()
      await themed(page)
      expect(await serious(page), 'job page').toEqual([])
      await page.getByRole('button', { name: 'Delete' }).click()
      await expect(page.getByRole('alertdialog')).toContainText('Delete this job?')
      expect(await serious(page), 'delete dialog').toEqual([])
    })

    test('a job that does not exist', async ({ page }) => {
      await ready(page, '/jobs/ffffffff-0000-4000-8000-000000000000')
      await expect(page.getByRole('alert')).toContainText('No job')
      await themed(page)
      expect(await serious(page)).toEqual([])
    })

    test('one queue', async ({ page }) => {
      await ready(page, '/queues/default')
      await expect(page.getByRole('heading', { name: 'default', level: 1 })).toBeVisible()
      await expect(page.getByRole('checkbox', { name: /^Select [0-9a-f-]{36}$/ }).first()).toBeVisible()
      await themed(page)
      expect(await serious(page)).toEqual([])
    })

    test('security: off, the setup with its QR code, and the recovery codes', async ({ page }) => {
      await ready(page, '/security')
      await expect(page.getByRole('button', { name: 'Set up two-factor authentication' })).toBeVisible()
      await themed(page)
      expect(await serious(page), 'off').toEqual([])
      await page.getByRole('button', { name: 'Set up two-factor authentication' }).click()
      await expect(page.getByRole('img', { name: 'QR code to scan with your authenticator app' })).toBeVisible()
      expect(await serious(page), 'setup').toEqual([])
      await page.getByLabel('Code from the app').fill('123456')
      await page.getByRole('button', { name: 'Turn on' }).click()
      await expect(page.getByTestId('recovery-codes')).toBeVisible()
      // The toast comes a moment after the dialog: wait for it, or it is measured while it fades in.
      await expect(page.getByText('Two-factor authentication is on')).toBeVisible()
      expect(await serious(page), 'recovery codes').toEqual([])
    })

    test('alerts: the three tabs and the new rule dialog', async ({ page }) => {
      await ready(page, '/alerts')
      await expect(page.getByRole('button', { name: 'Acknowledge' })).toBeVisible()
      await themed(page)
      expect(await serious(page), 'alerts').toEqual([])
      await page.getByRole('tab', { name: /Rules/ }).click()
      await expect(page.getByRole('switch').first()).toBeVisible()
      expect(await serious(page), 'rules').toEqual([])
      await page.getByRole('tab', { name: 'Channels' }).click()
      await expect(page.getByText('No channels')).toBeVisible()
      expect(await serious(page), 'channels').toEqual([])
      await page.getByRole('button', { name: 'New rule' }).click()
      await expect(page.getByRole('dialog')).toContainText('New alert rule')
      expect(await serious(page), 'new rule').toEqual([])
    })

    test('schedules', async ({ page }) => {
      await ready(page, '/schedules')
      await expect(page.locator('[data-testid^="schedule-"]').first()).toBeVisible()
      await themed(page)
      expect(await serious(page)).toEqual([])
    })

    test('access: users, tokens and the revoke dialog', async ({ page }) => {
      await ready(page, '/access')
      await expect(page.getByRole('row', { name: /olga@example.com/ })).toBeVisible()
      await expect(page.getByRole('button', { name: 'Revoke' }).first()).toBeVisible()
      await themed(page)
      expect(await serious(page), 'page').toEqual([])
      await page.getByRole('button', { name: 'Revoke' }).first().click()
      await expect(page.getByRole('alertdialog')).toBeVisible()
      expect(await serious(page), 'revoke dialog').toEqual([])
    })

    // What the console shows once: a new API token, and a join token with the command that uses it. The command is
    // wider than the dialog and scrolls, so the keyboard has to be able to reach it.
    test('the tokens shown once: a new API token and a worker join token', async ({ page }) => {
      await ready(page, '/access')
      await page.getByLabel('Name', { exact: true }).fill('ci-deploys')
      await page.getByRole('button', { name: 'Create token' }).click()
      await expect(page.getByRole('dialog').getByText(/^jq_/)).toBeVisible()
      await themed(page)
      expect(await serious(page), 'API token').toEqual([])
      await page.getByRole('dialog').getByRole('button', { name: 'Done' }).click()

      await ready(page, '/settings')
      await page.getByRole('tab', { name: 'Workers' }).click()
      const card = page.getByTestId('worker-join-card')
      await card.getByLabel('Name').fill('edge-us-2')
      await card.getByRole('button', { name: 'Create join token' }).click()
      const command = page.getByRole('dialog').getByRole('region', { name: 'Command that starts the worker' })
      await expect(command).toContainText('--worker')
      expect(await serious(page), 'join token').toEqual([])
      await command.focus()
      await expect(command).toBeFocused()
    })

    test('setup: the code, a wrong code, and the connections with a failed check', async ({ page }) => {
      await visit(page, '/setup')
      await expect(page.getByLabel('Setup code')).toBeVisible()
      await themed(page)
      expect(await serious(page), 'code').toEqual([])
      await page.getByLabel('Setup code').fill('nope')
      await page.getByRole('button', { name: 'Continue' }).click()
      await expect(page.getByRole('alert')).toBeVisible()
      expect(await serious(page), 'wrong code').toEqual([])
      await page.getByLabel('Setup code').fill('ABCD1234EFGH')
      await page.getByRole('button', { name: 'Continue' }).click()
      await expect(page.getByRole('button', { name: 'Test connections' })).toBeVisible()
      await page.getByLabel('Use TLS').check()
      await page.getByLabel('PostgreSQL URL').fill('mysql://not-postgres')
      await page.getByRole('button', { name: 'Test connections' }).click()
      await expect(page.getByRole('list', { name: 'Connection test' })).toContainText('PostgreSQL')
      expect(await serious(page), 'connections').toEqual([])
    })

    test('sign-in: the second-factor challenge and a wrong code', async ({ page }) => {
      await visit(page, '/login')
      await page.getByLabel('Username').fill('mfa')
      await page.getByLabel('Password').fill('any-password')
      await page.getByRole('button', { name: 'Sign in' }).click()
      await expect(page.getByText('Enter the code from your authenticator app.')).toBeVisible()
      await themed(page)
      expect(await serious(page), 'challenge').toEqual([])
      await page.getByLabel('Code').fill('000000')
      await page.getByRole('button', { name: 'Verify' }).click()
      await expect(page.getByRole('alert')).toBeVisible()
      expect(await serious(page), 'wrong code').toEqual([])
    })
  })
}
