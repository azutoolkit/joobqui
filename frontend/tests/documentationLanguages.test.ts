import { describe, expect, it } from 'vitest'
import { getDocById, type DocBlock } from '../utils/documentation'
import { DOCUMENTATION_CATALOG } from '../utils/documentationCatalog'

// The 9 language tabs of the docs, in order: the titles the console's language store and the website's
// DocsLanguageTabs both read.
const LANGUAGE_TABS = [
  '💎 Crystal',
  '🐍 Python',
  '🟦 TypeScript',
  '💎 Ruby',
  '🐹 Go',
  '🦀 Rust',
  '☕ Java',
  '🐘 PHP',
  '🟣 .NET',
]

// Pages whose application code is shown in every language.
const CONVERTED = [
  'tutorials/01-first-10-minutes',
  'tutorials/02-your-first-durable-workflow',
  'how-to/connect-your-environment',
  'how-to/seal-sensitive-job-payloads',
  'reference/api-and-webhooks',
  'reference/worker-sdk',
]

// Fences that are the same in every language (commands, configuration, payloads, diagrams).
const NEUTRAL = new Set(['bash', 'sh', 'shell', 'yaml', 'yml', 'json', 'text', 'toml', 'ini', 'dotenv', 'env', ''])

/** Every code block with the titles of the tab group that holds it, innermost first (none at top level). */
function codeBlocks(blocks: DocBlock[], groups: string[][] = []): { language: string; groups: string[][] }[] {
  const out: { language: string; groups: string[][] }[] = []
  for (const b of blocks) {
    if (b.type === 'code') out.push({ language: b.language, groups })
    else if (b.type === 'stepper') for (const s of b.steps) out.push(...codeBlocks(s.blocks, groups))
    else if (b.type === 'details') out.push(...codeBlocks(b.blocks, groups))
    else if (b.type === 'tabs') {
      const titles = b.tabs.map((t) => t.title)
      for (const t of b.tabs) out.push(...codeBlocks(t.blocks, [titles, ...groups]))
    }
  }
  return out
}

function tabGroups(blocks: DocBlock[]): string[][] {
  const out: string[][] = []
  for (const b of blocks) {
    if (b.type === 'stepper') for (const s of b.steps) out.push(...tabGroups(s.blocks))
    else if (b.type === 'details') out.push(...tabGroups(b.blocks))
    else if (b.type === 'tabs') {
      out.push(b.tabs.map((t) => t.title))
      for (const t of b.tabs) out.push(...tabGroups(t.blocks))
    }
  }
  return out
}

describe('code examples in all 9 languages', () => {
  for (const id of CONVERTED) {
    it(`${id}: every application code block sits in a 9-language tab group`, () => {
      const doc = getDocById(id)
      expect(doc.id).toBe(id)
      const code = codeBlocks(doc.blocks).filter((c) => !NEUTRAL.has(c.language) && c.language !== 'mermaid')
      expect(code.length).toBeGreaterThan(0)
      for (const c of code) {
        expect(c.groups[0], `${id}: a ${c.language} block outside any tab group`).toBeDefined()
        expect(c.groups[0], `${id}: a ${c.language} block in a group that is not the 9 languages`).toEqual(LANGUAGE_TABS)
      }
    })

    it(`${id}: language tab groups use the 9 titles in order`, () => {
      const groups = tabGroups(getDocById(id).blocks).filter((titles) => titles.some((t) => LANGUAGE_TABS.includes(t)))
      expect(groups.length).toBeGreaterThan(0)
      for (const titles of groups) expect(titles).toEqual(LANGUAGE_TABS)
    })
  }

  it('parses a language tab group nested in another tab (connect-your-environment, Option B)', () => {
    const doc = getDocById('how-to/connect-your-environment')
    const outer = tabGroups(doc.blocks).find((titles) => titles.some((t) => t.includes('Option B')))
    expect(outer).toHaveLength(2)
    expect(tabGroups(doc.blocks).filter((titles) => titles[0] === LANGUAGE_TABS[0])).toHaveLength(3)
  })

  // The 8 SDK packages are the ones .github/workflows/sdk-release.yml publishes (names in templates/sdks/<lang>/):
  // joobq-sdk (PyPI, RubyGems, crates.io), @joobq/sdk, github.com/azutoolkit/joobq-sdk-go, io.joobq:joobq-sdk,
  // joobq/sdk (Packagist) and JoobQ.Sdk. The docs must not name any other package.
  it('names only the SDK packages the release workflow publishes', () => {
    const wrong = [
      /pip install joobq(?!-sdk)/,
      /gem (install )?"?joobq(?!-sdk)\b/,
      /bundle add joobq(?!-sdk)/,
      /go get github\.com\/azutoolkit\/joobq(?!-sdk-go)/,
      /cargo add joobq(?!-sdk)/,
      /npm install (?!@joobq\/sdk)[@\w/-]*joobq/,
      /composer require (?!joobq\/sdk)[\w/-]*joobq/,
      /dotnet add package (?!JoobQ\.Sdk)/,
      /io\.joobq:(?!joobq-sdk)/,
    ]
    for (const entry of DOCUMENTATION_CATALOG) {
      for (const pattern of wrong) {
        expect(pattern.test(entry.markdown), `${entry.id} matches ${pattern}`).toBe(false)
      }
    }
  })
})
