import type { ExportFormat, ExportKind } from '~/types/job'

/** The address of a file download (`GET /api/v1/export/...`); the browser sends its session cookie with it. */
export function exportUrl(base: string, kind: ExportKind, format: ExportFormat, params: { queue?: string | null } = {}): string {
  const query = new URLSearchParams({ format })
  if (params.queue) query.set('queue', params.queue)
  return `${base.replace(/\/$/, '')}/api/v1/export/${kind}?${query}`
}
