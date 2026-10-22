export function formatDuration(ms: number): string {
  if (ms < 1000) return `${Math.round(ms)}ms`
  const s = ms / 1000
  if (s < 60) return `${s < 10 ? s.toFixed(1) : Math.round(s)}s`
  const m = Math.floor(s / 60)
  if (m < 60) return `${m}m ${Math.round(s % 60)}s`
  const h = Math.floor(m / 60)
  if (h < 24) return `${h}h ${m % 60}m`
  return `${Math.floor(h / 24)}d ${h % 24}h`
}

export function formatBytes(kb: number): string {
  if (kb < 1024) return `${Math.round(kb)} KB`
  const mb = kb / 1024
  return mb < 1024 ? `${mb.toFixed(mb < 10 ? 1 : 0)} MB` : `${(mb / 1024).toFixed(1)} GB`
}

export function formatCompact(n: number): string {
  return new Intl.NumberFormat('en', { notation: 'compact', maximumFractionDigits: 1 }).format(n)
}

export function formatNumber(n: number, digits = 0): string {
  return new Intl.NumberFormat('en', { maximumFractionDigits: digits, minimumFractionDigits: digits }).format(n)
}

export function formatRelative(ts: number, now = Date.now()): string {
  const delta = now - ts
  if (Math.abs(delta) < 5000) return 'just now'
  const text = formatDuration(Math.abs(delta))
  return delta >= 0 ? `${text} ago` : `in ${text}`
}

export function formatTime(ts: number): string {
  return new Date(ts).toLocaleTimeString('en', { hour12: false })
}

export function formatDateTime(ts: number): string {
  const d = new Date(ts)
  return `${d.toISOString().slice(0, 10)} ${d.toLocaleTimeString('en', { hour12: false })}`
}

export const shortId = (id: string, n = 8) => (id.length > n + 1 ? `${id.slice(0, n)}…` : id)

export const titleCase = (s: string) => s.replace(/_/g, ' ').replace(/\b\w/g, (c) => c.toUpperCase())
