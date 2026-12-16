import { fileURLToPath } from 'node:url'
import { defineConfig } from 'vitest/config'

export default defineConfig({
  // The tests do not need Nuxt's generated tsconfig (.nuxt/).
  tsconfig: './tsconfig.test.json',
  resolve: { alias: { '~': fileURLToPath(new URL('.', import.meta.url)) } },
  test: { include: ['tests/**/*.test.ts'], environment: 'node' },
})
