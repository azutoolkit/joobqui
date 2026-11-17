import { existsSync, readdirSync, readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { SDK_LANGUAGE_META, highlightCode } from '../utils/code-highlight'

const sdkDirs = readdirSync(new URL('../../sdks/', import.meta.url), { withFileTypes: true })
  .filter((entry) => entry.isDirectory())
  .map((entry) => entry.name)
const workersPage = readFileSync(new URL('../pages/workers/index.vue', import.meta.url), 'utf8')

describe('the console knows every generated SDK', () => {
  it('has highlighter metadata for each directory of sdks/', () => {
    for (const lang of sdkDirs) expect(Object.keys(SDK_LANGUAGE_META), lang).toContain(lang)
  })

  it('points each SDK to a polyglot demo file that exists', () => {
    for (const lang of sdkDirs) {
      const file = SDK_LANGUAGE_META[lang as keyof typeof SDK_LANGUAGE_META].file
      expect(existsSync(new URL(`../../${file}`, import.meta.url)), `${lang}: ${file}`).toBe(true)
    }
  })

  it('offers each SDK, and Crystal, on the workers page with a snippet', () => {
    for (const lang of ['crystal', ...sdkDirs]) {
      expect(workersPage, lang).toMatch(new RegExp(`const SDK_LANGS[^\\n]*'${lang}'`))
      expect(workersPage, lang).toMatch(new RegExp(`^  ${lang}: \``, 'm'))
    }
  })

  it('highlights Elixir module and function definitions as keywords', () => {
    const tokens = highlightCode('defmodule Shop do\n  defp charge(order), do: :ok').flatMap((line) => line.tokens)
    for (const word of ['defmodule', 'defp']) expect(tokens).toContainEqual({ type: 'keyword', text: word })
  })
})
