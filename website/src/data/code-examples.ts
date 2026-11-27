// The shape of a code sample shown in tabs (CodeTabs.astro). The Features, Workflows and Languages pages build theirs in
// showcase.ts and sdks.ts from the repository's own tested programs (src/lib/samples.mjs), never from code written for
// a page.

export type CodeLang =
  | 'crystal'
  | 'yaml'
  | 'bash'
  | 'dockerfile'
  | 'json'
  | 'text'
  | 'python'
  | 'typescript'
  | 'ruby'
  | 'go'
  | 'toml'
  | 'java'
  | 'php'
  | 'csharp'
  | 'rust'
  | 'elixir';

export interface CodeFile {
  filename: string;
  lang: CodeLang;
  code: string;
}

export interface CodeExample {
  id: string;
  label: string;
  /** One sentence under the tab, saying what the sample does. */
  caption: string;
  /** Edition pill in the tab header. Leave it out and set `badge` for samples that are not about one edition. */
  product?: 'oss' | 'pro' | 'console';
  /** Plain label shown instead of the edition pill. */
  badge?: string;
  files: CodeFile[];
}
