/** The self-hosted server's settings (`GET /api/v1/settings`). A secret's value is never sent: only `set`. */
export type SettingType = 'string' | 'bool' | 'int' | 'enum' | 'url' | 'secret' | 'list'

/** Where the value comes from now: the operator's environment (locked), the bootstrap file, the database, or the default. */
export type SettingSource = 'environment' | 'file' | 'database' | 'default'

export interface SettingGroup {
  id: string
  label: string
  /** Changes here are audited as critical (access, security, connections). */
  critical: boolean
}

export interface Setting {
  name: string
  group: string
  label: string
  type: SettingType
  help: string
  /** `file`: the bootstrap file on the data volume; `database`: shared by every instance; `none`: read-only. */
  store: 'file' | 'database' | 'none'
  /** `live`: applies within seconds on every web instance; `restart`: after a restart. */
  apply: 'live' | 'restart'
  editable: boolean
  /** Set by the environment: change it there. */
  locked: boolean
  secret: boolean
  set: boolean
  /** Null for a secret and for a setting at its default. */
  value: string | null
  default: string | null
  source: SettingSource
  options: string[]
  min: number | null
  max: number | null
  /** A saved value that differs from the one this instance started with. */
  pending_restart: boolean
  updated_at: number | null
  updated_by: string | null
  /** Saved, but this start left it out (with it the server would not have started): why, and what that means. */
  not_applied?: string | null
}

/** A saved value this start left out, or one it changed to fail closed because of it. */
export interface NotApplied {
  name: string
  reason: string
  effect: string
}

export interface SettingsList {
  groups: SettingGroup[]
  items: Setting[]
  /** What waits for a restart of this instance (`licence` after a reconnect or disconnect). */
  pending_restart: { name: string; label: string }[]
  /** Saved secrets the current key cannot open: they read as unset until entered again. */
  unreadable: string[]
  /** Changes with every start of the instance that answered: after a restart, the console waits for a new one. */
  boot_id: string
  not_applied: NotApplied[]
}

/** A partial change: a value, or null to go back to the default. */
export type SettingsChange = Record<string, string | null>

export interface SettingTest {
  ok: boolean
  message: string
}

export type SettingTestKind = 'redis' | 'postgres' | 'smtp'

export interface Reconnect {
  status: 'pending' | 'connected' | 'denied' | 'expired' | 'failed' | 'cancelled'
  user_code: string
  verification_uri: string
  verification_uri_complete: string
  expires_in: number
  error: string | null
}

export interface Licence {
  connected: boolean
  organization_id: string | null
  organization_name: string | null
  deployment_id: string | null
  tier: string | null
  status: string | null
  eligible: boolean | null
  origin: string | null
  /** Unix ms of this instance's last successful check-in. */
  last_check_in: number | null
  signed_check_ins: boolean
  /** The saved licence differs from the one this instance runs under: restart to use it. */
  restart_pending: boolean
  reconnect: Reconnect | null
  /** Trial mode: not connected, running on the organization's 14-day trial key until `expires_at` (Unix ms). `status` is then `trial` or `expired`. */
  trial?: { expires_at: number; ended: boolean } | null
}
