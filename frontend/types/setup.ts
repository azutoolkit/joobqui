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
  /**
   * Addresses to prefill (JOOBQUI_SETUP_SUGGEST_REDIS_URL, JOOBQUI_SETUP_SUGGEST_DATABASE_URL), never with a password;
   * null before the setup code was entered, and each null when not suggested or set by the environment.
   */
  suggested?: { redis_url: string | null; database_url: string | null } | null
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
