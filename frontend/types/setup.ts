/** What a server without configuration says about its setup (GET /api/v1/setup, public; answered only in setup mode). */
export interface SetupStatus {
  setup_required: true
  /** The setup code from the server's log was entered in this browser (a 30-minute cookie). */
  code_verified: boolean
  /** Where the settings will be saved, and whether that directory can be written. */
  data_dir: string
  data_dir_writable: boolean
  /** False in a container whose data directory is not a mounted volume: the settings would go with the container. */
  data_dir_persistent: boolean
  /** Settings the server's environment already sets: shown, not asked for. */
  locked: string[]
  /** The server needs a licence: the admin signs in with JoobQ before saving. */
  license_required: boolean
  /** This build can connect to JoobQ (POST /api/v1/setup/connect). */
  connect_available: boolean
  /** The organization the server was connected to, once done (`organization_name` is empty for a licence saved earlier). */
  connected: { organization_id: string; organization_name?: string; tier: string; origin: string } | null
  /** The device-code connect in progress (after the setup code was entered), or null. */
  connect?: SetupConnect | null
  /**
   * Trial mode: the organization's 14-day trial Pro key stands in for the licence (set in the server's environment, or
   * pasted with POST /api/v1/setup/trial). `expires_at` is Unix ms. Null without one, and before the setup code.
   */
  trial?: { organization_id: string; expires_at: number; ended: boolean } | null
  /** Why connecting with JOOBQUI_ENROLLMENT_TOKEN failed at start-up, or null. */
  enrollment_error?: string | null
  /**
   * Addresses to prefill (JOOBQUI_SETUP_SUGGEST_REDIS_URL, JOOBQUI_SETUP_SUGGEST_DATABASE_URL), never with a password;
   * null before the setup code was entered, and each null when not suggested or set by the environment.
   */
  suggested?: { redis_url: string | null; database_url: string | null } | null
}

/**
 * A device-code connect: the admin opens `verification_uri` (or `verification_uri_complete`), signs in to JoobQ and
 * approves `user_code`; the server polls the portal meanwhile. `status`: `pending`, `connected`, `denied` (an admin
 * denied it), `expired` (not approved within ten minutes), `failed` (`error` says why) or `cancelled` (replaced).
 */
export interface SetupConnect {
  status: 'pending' | 'connected' | 'denied' | 'expired' | 'failed' | 'cancelled'
  user_code: string
  verification_uri: string
  verification_uri_complete: string
  /** Seconds the code has left. */
  expires_in: number
  error: string | null
}

/** Redis by URL (redis://, rediss://, unix://) or by host and port. */
export interface SetupRedis {
  url?: string
  host?: string
  port?: number
  user?: string
  password?: string
  tls?: boolean
  tls_verify?: boolean
}

export interface SetupConnections {
  redis: SetupRedis
  database_url: string
}

export interface SetupInput extends SetupConnections {
  public_url: string
}

export interface SetupCheck {
  ok: boolean
  message: string
}

export interface SetupTestResult {
  redis: SetupCheck
  database: SetupCheck
}
