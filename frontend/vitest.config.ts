import { fileURLToPath } from 'node:url'
import { defineConfig } from 'vitest/config'

export default defineConfig({
  // Tests exercise self-hosted modules even after generating the SaaS srcDir.
  tsconfig: './tsconfig.test.json',
  resolve: { alias: { '~': fileURLToPath(new URL('.', import.meta.url)) } },
  test: { include: ['tests/**/*.test.ts'], environment: 'node' },
})
