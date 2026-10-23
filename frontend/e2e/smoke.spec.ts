import { expect, test, type ConsoleMessage } from '@playwright/test'

const ROUTES = ['/', '/workflows', '/workflow-schedules', '/queues', '/dlq', '/workers', '/settings']

test.describe('every page renders in mock mode', () => {
  for (const route of ROUTES) {
    test(route, async ({ page }, info) => {
      const problems: string[] = []
      page.on('console', (m: ConsoleMessage) => m.type() === 'error' && problems.push(m.text()))
      page.on('pageerror', (e) => problems.push(e.message))

      await page.goto(route)
      await expect(page.getByRole('main')).toBeVisible()
      await expect(page.locator('h1')).toBeVisible()
      await page.waitForTimeout(800) // let the mock load and a first realtime batch land
      await page.screenshot({ path: `shots/${info.project.name}${route === '/' ? '/index' : route}.png`.replace('//', '/'), fullPage: true })

      expect(problems, problems.join('\n')).toEqual([])
    })
  }
})
