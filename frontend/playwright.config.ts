import { defineConfig } from '@playwright/test'

const port = Number(process.env.E2E_PORT ?? 3100)

export default defineConfig({
  testDir: './e2e',
  timeout: 45_000,
  fullyParallel: true,
  reporter: [['list']],
  use: {
    baseURL: process.env.E2E_BASE_URL ?? `http://localhost:${port}`,
    // Playwright's own Chromium (`pnpm exec playwright install chromium`) unless PLAYWRIGHT_CHROMIUM points at another.
    launchOptions: { executablePath: process.env.PLAYWRIGHT_CHROMIUM || undefined },
    screenshot: 'only-on-failure',
  },
  // Serves the production build unless a server is already running. The mock backend's simulated failures are off:
  // they are random, and a browser test that sends a command would fail one run in thirty.
  webServer: process.env.E2E_BASE_URL
    ? undefined
    : { command: `NUXT_PUBLIC_MOCK_FAILURE_RATE=0 PORT=${port} node .output/server/index.mjs`, url: `http://localhost:${port}`, reuseExistingServer: true, timeout: 30_000 },
})
