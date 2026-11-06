import { beforeEach, describe, expect, it } from 'vitest'
import { createPinia, setActivePinia } from 'pinia'
import { useSdkLanguageStore } from '../stores/sdkLanguage'
import { getDocById, searchDocumentation } from '../utils/documentation'

describe('useSdkLanguageStore and polyglot Worker SDK documentation', () => {
  beforeEach(() => {
    setActivePinia(createPinia())
    if (typeof window !== 'undefined' && window.localStorage) {
      window.localStorage.removeItem('joobqui_sdk_language')
    }
  })

  it('resolves all 9 canonical SDK languages and discrete aliases without substring collisions', () => {
    const store = useSdkLanguageStore()

    expect(store.resolveLanguage('💎 Crystal')).toBe('crystal')
    expect(store.resolveLanguage('🐍 Python')).toBe('python')
    expect(store.resolveLanguage('🟦 TypeScript')).toBe('typescript')
    expect(store.resolveLanguage('💎 Ruby')).toBe('ruby')
    expect(store.resolveLanguage('🐹 Go')).toBe('go')
    expect(store.resolveLanguage('🦀 Rust')).toBe('rust')
    expect(store.resolveLanguage('☕ Java')).toBe('java')
    expect(store.resolveLanguage('🐘 PHP')).toBe('php')
    expect(store.resolveLanguage('🟣 .NET')).toBe('dotnet')
    expect(store.resolveLanguage('C# / .NET')).toBe('dotnet')

    // Ensure non-SDK UI tabs never falsely match 2-letter aliases
    expect(store.resolveLanguage('Direct-Redis Publishers')).toBeNull()
    expect(store.resolveLanguage('Events & Alerts')).toBeNull()
    expect(store.resolveLanguage('RBAC Matrix')).toBeNull()
  })

  it('persists and updates selectedLanguage across all 9 languages', () => {
    const store = useSdkLanguageStore()
    expect(store.selectedLanguage).toBe('crystal')

    store.setLanguage('python')
    expect(store.selectedLanguage).toBe('python')

    store.setLanguage('rust')
    expect(store.selectedLanguage).toBe('rust')
  })

  it('parses reference/worker-sdk with 9-language tabs in its job-definition and worker-startup sections and indexes prose for search', () => {
    const doc = getDocById('reference/worker-sdk')
    expect(doc.id).toBe('reference/worker-sdk')

    const tabBlocks = doc.blocks.filter((b) => b.type === 'tabs')
    expect(tabBlocks.length).toBe(2)

    const store = useSdkLanguageStore()
    for (const tb of tabBlocks) {
      if (tb.type === 'tabs') {
        expect(tb.tabs.length).toBe(9)
        const resolved = tb.tabs.map((t) => store.resolveLanguage(t.title))
        expect(resolved).toEqual([
          'crystal',
          'python',
          'typescript',
          'ruby',
          'go',
          'rust',
          'java',
          'php',
          'dotnet',
        ])
      }
    }

    const searchRes = searchDocumentation('NonRetryableError')
    expect(searchRes.some((r) => r.doc.id === 'reference/worker-sdk')).toBe(true)
  })
})
