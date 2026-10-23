import type { Page } from '@playwright/test'

/**
 * Opens a URL and waits until the app has hydrated. A click before that lands on server-rendered markup whose handlers are
 * not attached yet (a table row, a switch, a toggle) and does nothing, which on a slow machine fails the test at random.
 */
export async function visit(page: Page, url: string) {
  await page.goto(url)
  await page.waitForFunction(() => (window as unknown as { useNuxtApp?: () => { isHydrating: boolean } }).useNuxtApp?.().isHydrating === false)
}
