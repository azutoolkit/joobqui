import { defineConfig } from '@playwright/test'
const port = Number(process.env.CONSOLE_E2E_PORT ?? 3190)
// The tests run against the built console (control-plane build), not `nuxt dev`: a dev server compiles each page on its
// first visit, so on a slow machine the first tests hit their 5 second waits before the page existed.
const build = 'NUXT_CONTROL_PLANE=true NUXT_APP_BASE_URL=/ui/ pnpm exec nuxt generate'
export default defineConfig({
  testDir: './console-e2e', timeout: 60_000, workers: 1,
  use: { baseURL: process.env.CONSOLE_E2E_URL ?? `http://127.0.0.1:${port}`, launchOptions: { executablePath: process.env.PLAYWRIGHT_CHROMIUM || undefined }, screenshot: 'only-on-failure' },
  webServer: process.env.CONSOLE_E2E_URL ? undefined : { command: `${build} && node console-e2e/serve-static.mjs ${port}`, url: `http://127.0.0.1:${port}/ui/`, reuseExistingServer: true, timeout: 240_000 },
})
