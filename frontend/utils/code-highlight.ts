export type SdkHighlightLang =
  | 'crystal'
  | 'python'
  | 'typescript'
  | 'ruby'
  | 'go'
  | 'rust'
  | 'java'
  | 'php'
  | 'dotnet'
  | 'elixir'
  | 'sh'
  | 'json'

export type CodeTokenType =
  | 'comment'
  | 'string'
  | 'symbol'
  | 'keyword'
  | 'type'
  | 'function'
  | 'property'
  | 'number'
  | 'operator'
  | 'punctuation'
  | 'plain'

export interface CodeToken {
  type: CodeTokenType
  text: string
}

export interface HighlightedLine {
  lineNumber: number
  tokens: CodeToken[]
}

const KEYWORDS = new Set([
  // Shared / multi-language keywords
  'def',
  'defp',
  'defmodule',
  'class',
  'struct',
  'module',
  'include',
  'extend',
  'end',
  'do',
  'if',
  'else',
  'elsif',
  'unless',
  'case',
  'when',
  'then',
  'return',
  'yield',
  'self',
  'super',
  'true',
  'false',
  'nil',
  'null',
  'None',
  'True',
  'False',
  'Some',
  // Python / JS / TS
  'from',
  'import',
  'as',
  'lambda',
  'async',
  'await',
  'const',
  'let',
  'var',
  'function',
  'new',
  'export',
  'default',
  // Go / Rust / Java / C# / PHP
  'func',
  'package',
  'type',
  'map',
  'any',
  'error',
  'fn',
  'pub',
  'mut',
  'impl',
  'use',
  'final',
  'public',
  'private',
  'protected',
  'static',
  'extends',
  'implements',
  'array',
  'string',
  'int',
  'bool',
  'void',
  'object',
])

const DSL_FUNCTIONS = new Set([
  'workflow',
  'Workflow',
  'step',
  'Step',
  'retry_policy',
  'retryPolicy',
  'RetryPolicy',
  'compensation',
  'Compensation',
  'input',
  'Input',
  'output',
  'Output',
  'defineJob',
  'DefineJob',
  'Define',
  'of',
  'register_job',
  'register_workflow',
  'registerJob',
  'registerWorkflow',
  'RegisterJob',
  'RegisterWorkflow',
  'encrypted_property',
  'encrypted_fields',
  'retries',
  'queue',
  'perform',
  'start',
  'WithInput',
  'WithRetry',
])

const TOKEN_RULE = new RegExp(
  [
    // 1. Comments (# or //)
    '(?<comment>//.*$|#.*$)',
    // 2. Strings (double or single quoted, with escapes)
    '(?<string>"(?:\\\\.|[^"\\\\])*"|\'(?:\\\\.|[^\'\\\\])*\'|`(?:\\\\.|[^`\\\\])*`)',
    // 3. Decorators, instance/PHP vars, or Ruby/Crystal symbols (@foo, $foo, :foo)
    '(?<symbol>@[A-Za-z_]\\w*|\\$[A-Za-z_]\\w*|:(?=[A-Za-z_])[A-Za-z_]\\w*)',
    // 4. Named property / key followed by colon (e.g. order_id:, version:)
    '(?<property>\\b[A-Za-z_]\\w*(?=:(?!:)))',
    // 5. Numeric literals (with optional underscores/decimals)
    '(?<number>\\b\\d[\\d_]*(?:\\.\\d[\\d_]*)?\\b)',
    // 6. Rust macro or identifier
    '(?<ident>\\b[A-Za-z_]\\w*!?|\\b[A-Za-z_]\\w*)',
    // 7. Multi-char and single-char operators
    '(?<operator>->|=>|::|==|!=|<=|>=|[=+\\-*/|&<>!])',
    // 8. Punctuation
    '(?<punctuation>[(){}\\[\\].,;:])',
    // 9. Whitespace
    '(?<ws>\\s+)',
  ].join('|'),
  'gm',
)

export function tokenizeCodeLine(line: string): CodeToken[] {
  if (!line) return [{ type: 'plain', text: '' }]
  const tokens: CodeToken[] = []
  let lastIndex = 0

  for (const match of line.matchAll(TOKEN_RULE)) {
    const idx = match.index ?? 0
    if (idx > lastIndex) {
      tokens.push({ type: 'plain', text: line.slice(lastIndex, idx) })
    }
    const text = match[0]
    const groups = match.groups ?? {}

    if (groups.comment !== undefined) {
      tokens.push({ type: 'comment', text })
    } else if (groups.string !== undefined) {
      tokens.push({ type: 'string', text })
    } else if (groups.symbol !== undefined) {
      tokens.push({ type: 'symbol', text })
    } else if (groups.property !== undefined) {
      tokens.push({ type: 'property', text })
    } else if (groups.number !== undefined) {
      tokens.push({ type: 'number', text })
    } else if (groups.ident !== undefined) {
      const afterIdx = idx + text.length
      const nextChar = line.slice(afterIdx).match(/^\s*(\(|<)/)?.[1]
      if (KEYWORDS.has(text)) {
        tokens.push({ type: 'keyword', text })
      } else if (DSL_FUNCTIONS.has(text) || text.endsWith('!')) {
        tokens.push({ type: 'function', text })
      } else if (/^[A-Z]/.test(text)) {
        tokens.push({ type: 'type', text })
      } else if (nextChar === '(') {
        tokens.push({ type: 'function', text })
      } else {
        tokens.push({ type: 'plain', text })
      }
    } else if (groups.operator !== undefined) {
      tokens.push({ type: 'operator', text })
    } else if (groups.punctuation !== undefined) {
      tokens.push({ type: 'punctuation', text })
    } else {
      tokens.push({ type: 'plain', text })
    }

    lastIndex = idx + text.length
  }

  if (lastIndex < line.length) {
    tokens.push({ type: 'plain', text: line.slice(lastIndex) })
  }

  return tokens
}

export function highlightCode(code: string): HighlightedLine[] {
  return code.split('\n').map((line, idx) => ({
    lineNumber: idx + 1,
    tokens: tokenizeCodeLine(line),
  }))
}

export const SDK_LANGUAGE_META: Record<
  SdkHighlightLang,
  { label: string; file: string; runtime: string; badgeClass: string }
> = {
  crystal: {
    label: 'Crystal',
    file: 'src/demo_worker.cr',
    runtime: 'Crystal 1.22 · JoobQ Pro DSL',
    badgeClass: 'border-slate-400/40 bg-slate-500/10 text-slate-700 dark:text-slate-200',
  },
  python: {
    label: 'Python',
    file: 'examples/polyglot-demo/python/app.py',
    runtime: 'Python 3.12 · joobq SDK',
    badgeClass: 'border-sky-500/40 bg-sky-500/10 text-sky-700 dark:text-sky-300',
  },
  typescript: {
    label: 'TypeScript',
    file: 'examples/polyglot-demo/typescript/app.ts',
    runtime: 'Node 22 / TS · @joobq/sdk',
    badgeClass: 'border-blue-500/40 bg-blue-500/10 text-blue-700 dark:text-blue-300',
  },
  ruby: {
    label: 'Ruby',
    file: 'examples/polyglot-demo/ruby/app.rb',
    runtime: 'Ruby 3.3 · joobq-sdk',
    badgeClass: 'border-rose-500/40 bg-rose-500/10 text-rose-700 dark:text-rose-300',
  },
  go: {
    label: 'Go',
    file: 'examples/polyglot-demo/go/main.go',
    runtime: 'Go 1.23 · joobq-go',
    badgeClass: 'border-cyan-500/40 bg-cyan-500/10 text-cyan-700 dark:text-cyan-300',
  },
  rust: {
    label: 'Rust',
    file: 'examples/polyglot-demo/rust/src/main.rs',
    runtime: 'Rust 2024 · joobq-rs',
    badgeClass: 'border-orange-500/40 bg-orange-500/10 text-orange-700 dark:text-orange-300',
  },
  java: {
    label: 'Java',
    file: 'examples/polyglot-demo/java/App.java',
    runtime: 'Java 21 · io.joobq.sdk',
    badgeClass: 'border-amber-500/40 bg-amber-500/10 text-amber-700 dark:text-amber-300',
  },
  php: {
    label: 'PHP',
    file: 'examples/polyglot-demo/php/app.php',
    runtime: 'PHP 8.3 · joobq/sdk',
    badgeClass: 'border-indigo-500/40 bg-indigo-500/10 text-indigo-700 dark:text-indigo-300',
  },
  dotnet: {
    label: '.NET',
    file: 'examples/polyglot-demo/dotnet/Program.cs',
    runtime: '.NET 9 C# · JoobQ.Sdk',
    badgeClass: 'border-purple-500/40 bg-purple-500/10 text-purple-700 dark:text-purple-300',
  },
  elixir: {
    label: 'Elixir',
    file: 'examples/polyglot-demo/elixir/app.exs',
    runtime: 'Elixir 1.16 · joobq_ex',
    badgeClass: 'border-fuchsia-500/40 bg-fuchsia-500/10 text-fuchsia-700 dark:text-fuchsia-300',
  },
  sh: {
    label: 'Shell',
    file: 'terminal',
    runtime: 'Bash / Zsh',
    badgeClass: 'border-emerald-500/40 bg-emerald-500/10 text-emerald-700 dark:text-emerald-300',
  },
  json: {
    label: 'JSON',
    file: 'payload.json',
    runtime: 'JSON',
    badgeClass: 'border-amber-500/40 bg-amber-500/10 text-amber-700 dark:text-amber-300',
  },
}
