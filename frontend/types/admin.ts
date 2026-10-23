import type { Role } from '~/types/api'

export type AuditOutcome = 'success' | 'failure' | 'denied'

/** One recorded action (times are unix milliseconds). Never holds a request body or a secret. */
export interface AuditEvent {
  id: number
  at: number
  actor: string
  role: Role | ''
  client: string
  action: string
  target: string
  detail: string | null
  outcome: AuditOutcome
  request_id: string
}

export interface AuditFilter {
  actor?: string
  action?: string
  outcome?: AuditOutcome
  /** A date (YYYY-MM-DD) or unix milliseconds; `to` as a date covers that whole day. */
  from?: string
  to?: string
  cursor?: string
  limit?: number
}

export type ExportFormat = 'csv' | 'json'

export type TokenStatus = 'active' | 'expired' | 'revoked'

/** A managed API token as listed: the token itself is shown once, when it is created. */
export interface ApiToken {
  id: number
  name: string
  role: Role
  created_by: string
  created_at: number
  expires_at: number | null
  last_used_at: number | null
  revoked_at: number | null
  status: TokenStatus
}

export interface CreatedToken {
  token: ApiToken
  secret: string
}

export interface NewToken {
  name: string
  role: Role
  expires_in_days?: number
}

/** An account as the access page lists it. */
export interface Member {
  id: number
  email: string
  username: string
  role: Role
  active: boolean
  created_at: number
}
