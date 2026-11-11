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
    /** Whether this deployment holds a valid JoobQ Pro licence. When false, every Pro feature below is also false and
     * the console hides or explains Pro pages rather than calling a route that answers 402 pro_required. */
    pro?: boolean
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
    /** Workflow engine features of "Workflow search attributes, schedules and lifecycle"; a server that does not report one lacks it. */
    search_attributes?: boolean
    workflow_schedules?: boolean
    workflow_versioning?: boolean
    continue_as_new?: boolean
    workflow_updates?: boolean
    workflow_replay?: boolean
    /** True only while the server prunes finished workflows (`JOOBQUI_WORKFLOW_RETENTION_DAYS`). */
    workflow_retention?: boolean
    /** Worker build ids: the builds page, pins on runs, re-pinning. */
    workflow_build_ids?: boolean
    /** Cancellation scopes of a workflow, and the `cancelled` step status. */
    workflow_scopes?: boolean
    /** True only while the server has a history archive (`JOOBQUI_WORKFLOW_ARCHIVE_DIR`). */
    workflow_archive?: boolean
  }
  limits: { max_page: number; max_payload_bytes: number }
  /** The plan in force, read by the server at each request. Absent when the server has no licence (the console then locks nothing). */
  plan?: Plan | null
}

/** The plan a licence carries: what it unlocks beyond Core, and whether it has lapsed (the server is then at Community). */
export interface Plan {
  tier: string
  /** Features beyond SSO the plan unlocks, such as `audit_export`. */
  features: string[]
  sso: boolean
  /** Console accounts the plan allows; 0 is unlimited. */
  max_users: number
  status: string
  lapsed: boolean
  grace_until?: string | null
}

/** What a plan can unlock; the server enforces each of them. */
export type PlanFeature = 'sso' | 'audit_export'

/** The plan that includes a feature, for "included in ..." text. */
export const PLAN_FOR_FEATURE: Record<PlanFeature, string> = { sso: 'Enterprise', audit_export: 'Enterprise' }

/** Whether the plan in force unlocks a feature. Without plan information (no licence, or a server that does not report one) nothing is locked. */
export function planAllows(capabilities: Capabilities | null, feature: PlanFeature): boolean {
  const plan = capabilities?.plan
  if (!plan) return true
  return feature === 'sso' ? plan.sso : plan.features.includes(feature)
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
  pro: true,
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
  search_attributes: true,
  workflow_schedules: true,
  workflow_versioning: true,
  continue_as_new: true,
  workflow_updates: true,
  workflow_replay: true,
  workflow_retention: true,
  workflow_build_ids: true,
  workflow_scopes: true,
  workflow_archive: true,
}

/** Flags a server that predates them does not send: absent means unsupported, unlike the older flags (absent means supported). */
export const OPT_IN_FEATURES: readonly string[] = ['search_attributes', 'workflow_schedules', 'workflow_versioning', 'continue_as_new', 'workflow_updates', 'workflow_replay', 'workflow_retention', 'workflow_build_ids', 'workflow_scopes', 'workflow_archive']

/**
 * Whether a feature is on. Before the capabilities have loaded everything is on (no flash of "not available"); afterwards a flag the
 * server did not send is on for the older features and off for the newer ones (`OPT_IN_FEATURES`).
 */
export function featureOn(capabilities: Capabilities | null, feature: keyof Capabilities['features']): boolean {
  if (!capabilities) return true
  const flag = capabilities.features[feature]
  return flag !== undefined ? flag : !OPT_IN_FEATURES.includes(feature)
}
