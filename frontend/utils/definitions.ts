import type { WorkflowDefinitionPage, WorkflowDefinitionQuery } from '~/types/workflow'

/** Rows the list asks for at a time; the server's limit is 200. */
export const DEFINITIONS_PAGE = 50
export const DEFINITIONS_MAX_PAGE = 200

/**
 * What `GET /workflow-definitions` does, over names already in order: a case-insensitive substring match, then one page.
 * The cursor is an offset, as the server's is (there it is opaque). The mock backend answers with it.
 */
export function pageDefinitions(names: readonly string[], query: WorkflowDefinitionQuery = {}): WorkflowDefinitionPage {
  const needle = (query.q ?? '').trim().toLowerCase()
  const matching = needle ? names.filter((name) => name.toLowerCase().includes(needle)) : names
  const limit = Math.min(Math.max(query.limit ?? DEFINITIONS_PAGE, 1), DEFINITIONS_MAX_PAGE)
  const offset = Math.max(Number.parseInt(query.cursor ?? '0', 10) || 0, 0)
  const more = offset + limit < matching.length
  return { items: matching.slice(offset, offset + limit).map((name) => ({ name })), next_cursor: more ? String(offset + limit) : null, total: matching.length, truncated: false }
}

const STEMS = ['invoice-run', 'tenant-sync', 'nightly-export', 'kyc-review', 'ledger-rollup', 'email-digest']

/** The mock's names: the scenarios' plus `extra` made-up ones (`?definitions=1500` on the URL), in the server's order. */
export function mockDefinitionNames(scenarios: readonly string[], extra: number): string[] {
  const made = Array.from({ length: Math.max(0, Math.min(Math.floor(extra) || 0, 20_000)) }, (_, i) => `${STEMS[i % STEMS.length]}-${String(i).padStart(4, '0')}`)
  return [...new Set([...scenarios, ...made])].sort()
}
