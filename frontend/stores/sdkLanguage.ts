import { computed } from 'vue'
import { defineStore } from 'pinia'
import { useLocalStorage } from '@vueuse/core'

export type SdkLanguage =
  | 'crystal'
  | 'python'
  | 'typescript'
  | 'ruby'
  | 'go'
  | 'rust'
  | 'java'
  | 'php'
  | 'dotnet'

export interface SdkLanguageMeta {
  id: SdkLanguage
  name: string
  icon: string
  badge: string
  package: string
  fileExt: string
  aliases: string[]
  highlightLang: string
}

export const SDK_LANGUAGES: Record<SdkLanguage, SdkLanguageMeta> = {
  crystal: {
    id: 'crystal',
    name: 'Crystal',
    icon: '💎',
    badge: 'JoobQ / JoobQ Pro',
    package: 'azutoolkit/joobq',
    fileExt: '.cr',
    aliases: ['cr', 'crystal'],
    highlightLang: 'crystal',
  },
  python: {
    id: 'python',
    name: 'Python',
    icon: '🐍',
    badge: 'joobq (sdks/python)',
    package: 'sdks/python (copy it; not on PyPI)',
    fileExt: '.py',
    aliases: ['py', 'python'],
    highlightLang: 'python',
  },
  typescript: {
    id: 'typescript',
    name: 'TypeScript',
    icon: '🟦',
    badge: 'sdks/typescript',
    package: 'sdks/typescript/src/index.ts (import by path; not on npm)',
    fileExt: '.ts',
    aliases: ['ts', 'typescript', 'js', 'javascript', 'node', 'nodejs', 'node.js'],
    highlightLang: 'typescript',
  },
  ruby: {
    id: 'ruby',
    name: 'Ruby',
    icon: '💎',
    badge: 'sdks/ruby',
    package: 'sdks/ruby/lib/joobq.rb (require_relative; not a published gem)',
    fileExt: '.rb',
    aliases: ['rb', 'ruby'],
    highlightLang: 'ruby',
  },
  go: {
    id: 'go',
    name: 'Go',
    icon: '🐹',
    badge: 'github.com/azutoolkit/joobq-sdk-go',
    package: 'sdks/go (go.mod replace; not fetchable with go get)',
    fileExt: '.go',
    aliases: ['go', 'golang'],
    highlightLang: 'go',
  },
  rust: {
    id: 'rust',
    name: 'Rust',
    icon: '🦀',
    badge: 'joobq crate (sdks/rust)',
    package: 'joobq = { path = "sdks/rust" } (not on crates.io)',
    fileExt: '.rs',
    aliases: ['rs', 'rust'],
    highlightLang: 'rust',
  },
  java: {
    id: 'java',
    name: 'Java',
    icon: '☕',
    badge: 'io.joobq.JoobQClient',
    package: 'sdks/java (compile with your sources; not on Maven Central)',
    fileExt: '.java',
    aliases: ['java'],
    highlightLang: 'java',
  },
  php: {
    id: 'php',
    name: 'PHP',
    icon: '🐘',
    badge: 'JoobQ namespace (sdks/php)',
    package: 'sdks/php/src/JoobQClient.php (require_once; not on Packagist)',
    fileExt: '.php',
    aliases: ['php'],
    highlightLang: 'php',
  },
  dotnet: {
    id: 'dotnet',
    name: '.NET',
    icon: '🟣',
    badge: 'JoobQ namespace (sdks/dotnet)',
    package: 'sdks/dotnet/JoobQClient.cs (copy into the project; not on NuGet)',
    fileExt: '.cs',
    aliases: ['dotnet', '.net', 'c#', 'csharp', 'cs'],
    highlightLang: 'csharp',
  },
}

export const useSdkLanguageStore = defineStore('sdkLanguage', () => {
  const rawStored = useLocalStorage<string>('joobqui_sdk_language', 'crystal')

  const selectedLanguage = computed<SdkLanguage>({
    get: () => {
      if (rawStored.value && rawStored.value in SDK_LANGUAGES) {
        return rawStored.value as SdkLanguage
      }
      return 'crystal'
    },
    set: (val: SdkLanguage) => {
      rawStored.value = val
    },
  })

  function setLanguage(lang: SdkLanguage) {
    selectedLanguage.value = lang
  }

  function resolveLanguage(title: string): SdkLanguage | null {
    if (!title || typeof title !== 'string') return null

    const tokens = title
      .toLowerCase()
      .replace(/[^\w#+.]/g, ' ')
      .split(/\s+/)
      .map((t) => t.trim().replace(/^[^a-z0-9#+.]+|[^a-z0-9#+]+$/g, ''))
      .filter(Boolean)

    if (tokens.length === 0) return null

    // Tier 1: Canonical language ID exact match
    for (const id of Object.keys(SDK_LANGUAGES)) {
      if (tokens.includes(id)) return id as SdkLanguage
    }

    // Tier 2: Long aliases (> 2 chars, e.g. 'golang', 'csharp', 'node', 'nodejs', 'node.js', '.net')
    for (const [id, meta] of Object.entries(SDK_LANGUAGES)) {
      for (const alias of meta.aliases) {
        if (alias.length > 2 && tokens.includes(alias)) return id as SdkLanguage
      }
    }

    // Tier 3: Standalone short aliases (<= 2 chars, e.g. 'cr', 'ts', 'rs', 'cs', 'rb', 'py', 'js', 'c#')
    for (const [id, meta] of Object.entries(SDK_LANGUAGES)) {
      for (const alias of meta.aliases) {
        if (alias.length <= 2 && tokens.includes(alias)) return id as SdkLanguage
      }
    }

    return null
  }

  return {
    selectedLanguage,
    setLanguage,
    resolveLanguage,
    languages: SDK_LANGUAGES,
    languageList: Object.values(SDK_LANGUAGES),
  }
})
