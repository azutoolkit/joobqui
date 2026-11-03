import type { AuditFilter } from '~/types/admin'
import type { ExportFormat } from '~/types/job'

/** The query string parameters for a filter: only what is set. */
export function auditQuery(filter: AuditFilter = {}, format?: ExportFormat): Record<string, string | number> {
  const query: Record<string, string | number> = {}
  for (const [key, value] of Object.entries(filter)) {
    if (value !== undefined && value !== null && String(value).trim() !== '') query[key] = typeof value === 'number' ? value : String(value).trim()
  }
  if (format) query.format = format
  return query
}

/** `/api/v1/audit?...`, a link the browser can follow to save an export (the session cookie goes with it). */
export function auditExportUrl(filter: AuditFilter, format: ExportFormat): string {
  const { cursor: _cursor, limit: _limit, ...selection } = filter
  return `/api/v1/audit?${new URLSearchParams(Object.entries(auditQuery(selection, format)).map(([k, v]) => [k, String(v)]))}`
}
