import { ApiError } from '~/types/api'
import type { Setting, SettingGroup, SettingsChange, SettingsList } from '~/types/settings'

/** What the admin typed: a value, `null` to go back to the default, absent when the field was not touched. */
export type SettingsDraft = Record<string, string | null>

export interface GroupView extends SettingGroup {
  items: Setting[]
}

/** One category of the Settings page's left-hand navigation; *dirty* counts its unsaved changes. */
export interface SettingsTab {
  id: string
  label: string
  section: string
  icon?: unknown
  dirty?: number
}

/** The tab to show: the one asked for when it exists, else the first. */
export function activeTab(tabs: SettingsTab[], wanted: string | null | undefined): string {
  return tabs.find((t) => t.id === wanted)?.id ?? tabs[0]?.id ?? ''
}

/** The groups in the server's order, each with its settings; empty groups are left out. */
export function groupSettings(list: SettingsList): GroupView[] {
  return list.groups.map((g) => ({ ...g, items: list.items.filter((i) => i.group === g.id) })).filter((g) => g.items.length > 0)
}

/** The change to send for *items*: only editable fields whose draft differs from what is saved (a secret is sent only when replaced or cleared). */
export function changeFor(items: Setting[], draft: SettingsDraft): SettingsChange {
  const change: SettingsChange = {}
  for (const item of items) {
    if (!item.editable || !(item.name in draft)) continue
    const wanted = draft[item.name]
    if (wanted === undefined) continue
    if (wanted === null) {
      if (item.set) change[item.name] = null
    } else if (item.secret) {
      if (wanted.trim() !== '') change[item.name] = wanted
    } else if (wanted.trim() !== (item.value ?? '')) {
      change[item.name] = wanted.trim() === '' ? null : wanted.trim()
    }
  }
  return change
}

/** The per-field messages of a `422 invalid_settings`, else an empty object. */
export function fieldErrors(error: unknown): Record<string, string> {
  if (!(error instanceof ApiError) || error.code !== 'invalid_settings') return {}
  const fields = (error.details as { fields?: Record<string, string> } | undefined)?.fields
  return fields && typeof fields === 'object' ? { ...fields } : {}
}

/** The value a field shows: the draft, else the saved value, else empty (the default is the placeholder). */
export function shownValue(item: Setting, draft: SettingsDraft): string {
  if (item.name in draft) return draft[item.name] ?? ''
  return item.secret ? '' : (item.value ?? '')
}

/** Where a value comes from, in words. */
export function sourceLabel(item: Setting): string {
  switch (item.source) {
    case 'environment': return 'Set by the environment'
    case 'file': return 'Saved on the data volume'
    case 'database': return 'Saved in PostgreSQL'
    default: return item.default !== null ? `Default (${item.default})` : 'Not set'
  }
}

/** Which connection test belongs to a group, if any. */
export function testsFor(group: string): ('redis' | 'postgres' | 'smtp')[] {
  if (group === 'connections') return ['redis', 'postgres']
  if (group === 'mail') return ['smtp']
  return []
}

/** The names a test reads, so it is given the unsaved values of those only. */
export function testValues(kind: 'redis' | 'postgres' | 'smtp', items: Setting[], draft: SettingsDraft): SettingsChange {
  const prefix = kind === 'redis' ? 'REDIS_' : kind === 'smtp' ? 'SMTP_' : 'DATABASE_URL'
  const change = changeFor(items.filter((i) => i.name.startsWith(prefix)), draft)
  return Object.fromEntries(Object.entries(change).filter(([, v]) => v !== null))
}

const SIEM_NAMES = ['JOOBQUI_SIEM_URL', 'JOOBQUI_SIEM_TOKEN']

/**
 * The Audit streaming group without an Enterprise licence is read-only, with the reason; *clear* is the change that removes a
 * destination saved earlier (both names to null, the one change the server still takes), or null when nothing is saved or the
 * environment sets a name (the server refuses to change that one, so the button would only fail: *environment* says so).
 */
export function auditStreaming(supported: boolean, items: Setting[]): { editable: boolean; message: string | null; clear: SettingsChange | null; environment: boolean } {
  if (supported) return { editable: true, message: null, clear: null, environment: false }
  const siem = items.filter((i) => SIEM_NAMES.includes(i.name))
  const environment = siem.some((i) => i.locked)
  const saved = !environment && siem.some((i) => i.set)
  return { editable: false, message: 'Streaming the audit log to a SIEM needs an Enterprise licence', clear: saved ? Object.fromEntries(SIEM_NAMES.map((n) => [n, null])) : null, environment }
}
