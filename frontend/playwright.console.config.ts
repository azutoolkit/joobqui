import { defineConfig } from '@playwright/test'
const port = Number(process.env.CONSOLE_E2E_PORT ?? 3190)
export default defineConfig({
  testDir: './console-e2e', timeout: 60_000, workers: 1,
  use: { baseURL: process.env.CONSOLE_E2E_URL ?? `http://127.0.0.1:${port}`, launchOptions: { executablePath: process.env.PLAYWRIGHT_CHROMIUM || undefined }, screenshot: 'only-on-failure' },
  webServer: process.env.CONSOLE_E2E_URL ? undefined : { command: `NUXT_CONTROL_PLANE=true NUXT_APP_BASE_URL=/ui/ pnpm exec nuxt dev --host 127.0.0.1 --port ${port}`, url: `http://127.0.0.1:${port}/ui/`, reuseExistingServer: true, timeout: 90_000 },
})
