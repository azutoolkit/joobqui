export interface ApiErrorBody {
  error: { code: string; message: string; details?: unknown; request_id?: string }
}

/** Raised by every driver; `code` is stable, `message` is for people. */
export class ApiError extends Error {
  constructor(
    public readonly code: string,
    message: string,
    public readonly status = 0,
    public readonly details?: unknown,
  ) {
    super(message)
    this.name = 'ApiError'
  }

  get unauthenticated(): boolean {
    return this.code === 'unauthenticated' || this.status === 401
  }

  /** A viewer tried to change something: only operators and admins may. */
  get forbiddenRole(): boolean {
    return this.code === 'forbidden_role'
  }

  /** The password was right but the account has a second factor: `mfaChallenge` is what to send with the code. */
  get mfaRequired(): boolean {
    return this.code === 'mfa_required'
  }

  get mfaChallenge(): string | null {
    const challenge = (this.details as { challenge?: unknown } | undefined)?.challenge
    return typeof challenge === 'string' ? challenge : null
  }
}

export interface Page<T> {
  items: T[]
  next_cursor: string | null
}

/** Who may create an account: anyone, anyone with an invite code, or nobody (an administrator makes them). */
export type SignUpPolicy = 'open' | 'invite' | 'closed'

/** The answer to creating an account: with email verification on, the account stays inactive until the mailed link is followed. */
export interface AccountCreated {
  user: string
  verification_required: boolean
}

/** What the server supports; the UI shows an explanation instead of a broken page for `false`. */
export interface Capabilities {
  api_version: number
  versions: Record<string, string>
  sign_up?: SignUpPolicy
  /** Single sign-on through OpenID Connect: whether to show the button, what to call it, and whether passwords are closed to non-admins. */
  sso?: { enabled: boolean; name: string; only: boolean }
  features: {
    workflows: boolean
    signals: boolean
    queries: boolean
    time_travel: boolean
    queue_pause: boolean
    queue_concurrency: boolean
    dlq_bulk: boolean
    worker_registry: boolean
    latency_percentiles: boolean
    latency_by_queue?: boolean
    realtime_stream: boolean
    schedules?: boolean
  }
  limits: { max_page: number; max_payload_bytes: number }
}

/** What the signed-in caller may do: viewers read, operators also change queues, dead letters and workflows, admins also manage users. */
export type Role = 'viewer' | 'operator' | 'admin'

export interface SessionInfo {
  user: string
  expires_at: number | null
  role: Role
  /** The account must set up two-factor authentication before the session may do anything else. */
  mfa_enrolling?: boolean
}

export const ALL_FEATURES_ON: Capabilities['features'] = {
  workflows: true,
  signals: true,
  queries: true,
  time_travel: true,
  queue_pause: true,
  queue_concurrency: true,
  dlq_bulk: true,
  worker_registry: true,
  latency_percentiles: true,
  latency_by_queue: true,
  realtime_stream: true,
  schedules: true,
}
