require "json"
require "uri"
require "../api/sdk_version"

module JoobQUI::Settings
  # A value the console sent that the setting does not take. The message names the setting's rule, never the value.
  class Invalid < Exception
  end

  enum Group
    Connections
    Access
    SignIn
    Mail
    Security
    Retention
    Workflows
    Alerts
    Audit
    Runtime

    def label : String
      case self
      when .sign_in? then "Sign-in & SSO"
      when .audit?   then "Audit streaming"
      else                to_s
      end
    end

    def wire : String
      to_s.underscore
    end

    # A change in these groups changes who gets in, what protects the data, where it lives or goes (mail), how long the
    # evidence is kept (retention), who is told (alerts) or where the audit trail is sent (audit streaming): its audit row is written first (`critical`), and the change is
    # refused when it cannot be.
    def critical? : Bool
      !(workflows? || runtime?)
    end
  end

  enum Kind
    String
    Bool
    Int
    Enum
    Url
    Secret
    List

    def wire : ::String
      to_s.downcase
    end
  end

  # Where a saved value lives: `File` is the bootstrap file on the data volume (what a process needs before it can reach
  # PostgreSQL), `Database` the `settings` table (shared by every instance), `None` a read-only setting shown as it is
  # (the catalogue has none today: what only the environment decides is in `EXEMPT`).
  enum Storage
    File
    Database
    None
  end

  # How a saved value takes effect: `Live` within seconds on every web instance (`Settings::Live`), `Restart` once the
  # process restarts (the console offers the restart).
  enum Apply
    Live
    Restart
  end

  # One setting the console can show and, unless read-only, change. *default* is what applies when nothing sets it
  # (shown, never stored); *min*/*max* bound an `Int`; *options* are the words an `Enum` takes, or that each item of a
  # `List` must be when given; *schemes* the URL schemes a `Url` (or a `Secret` holding a URL) may use. *worker*: a
  # `--worker` process reads it, so a worker that joined by token gets it in its bundle (`WorkerBundle`).
  record Entry, name : String, group : Group, label : String, kind : Kind, store : Storage, apply : Apply, help : String,
    default : String? = nil, min : Int64? = nil, max : Int64? = nil, options : Array(String) = [] of String,
    schemes : Array(String)? = nil, worker : Bool = false do
    def secret? : Bool
      kind.secret?
    end

    def editable? : Bool
      !store.none?
    end

    def live? : Bool
      apply.live?
    end
  end

  # Every setting of the self-hosted server the console knows about, built from `deploy/selfhosted.env.example`. The
  # environment still wins over all of them (see `Settings::Boot`). Names that are read in `src/` but are not here are
  # in `EXEMPT`, each with the reason; `spec/settings/catalog_spec.cr` fails when a name is in neither.
  module Catalog
    LIVE_WEB = " Applies within seconds on every web instance; --worker processes pick it up when they restart."

    ENTRIES = [
      # --- Connections: in the bootstrap file, tested before they are saved ------------------------------------------
      Entry.new("DATABASE_URL", Group::Connections, "PostgreSQL URL", Kind::Secret, Storage::File, Apply::Restart,
        "postgres://user:password@host:5432/database. Accounts, tokens, the audit log, channels and these settings live there. Tested before it is saved.",
        schemes: %w[postgres postgresql]),
      Entry.new("REDIS_URL", Group::Connections, "Redis URL", Kind::Secret, Storage::File, Apply::Restart,
        "redis://[user:password@]host[:port][/db], rediss:// for TLS, or unix:///path.sock. REDIS_HOST, REDIS_PORT, REDIS_USER and REDIS_PASS below override its parts. Tested before it is saved.",
        schemes: %w[redis rediss unix], worker: true),
      Entry.new("REDIS_HOST", Group::Connections, "Redis host", Kind::String, Storage::File, Apply::Restart,
        "Host name or address of Redis (JoobQ's data, the live stream, throttles, leases).", default: "localhost", worker: true),
      Entry.new("REDIS_PORT", Group::Connections, "Redis port", Kind::Int, Storage::File, Apply::Restart,
        "TCP port of Redis.", default: "6379", min: 1_i64, max: 65535_i64, worker: true),
      Entry.new("REDIS_USER", Group::Connections, "Redis user", Kind::String, Storage::File, Apply::Restart,
        "ACL user (Redis 6+). Empty: the default user.", worker: true),
      Entry.new("REDIS_PASS", Group::Connections, "Redis password", Kind::Secret, Storage::File, Apply::Restart,
        "Password of Redis (or of the ACL user).", worker: true),
      Entry.new("REDIS_TLS", Group::Connections, "Redis over TLS", Kind::Bool, Storage::File, Apply::Restart,
        "Connect to Redis over TLS (also implied by rediss://).", default: "false", worker: true),
      Entry.new("REDIS_TLS_VERIFY", Group::Connections, "Check the Redis certificate", Kind::Bool, Storage::File, Apply::Restart,
        "Check the server certificate's chain and that it was issued for the host name. Turn it off only for a test server.", default: "true", worker: true),
      Entry.new("REDIS_CA_FILE", Group::Connections, "Redis CA file", Kind::String, Storage::File, Apply::Restart,
        "Path of a PEM file with authorities to trust in addition to the system's. Needs TLS on."),
      Entry.new("JOOBQUI_PUBLIC_URL", Group::Connections, "Public address", Kind::Url, Storage::File, Apply::Restart,
        "The https address people open the console at, without a path. The licence is issued for it: to move the server to another address, disconnect it, change this, restart, and connect again.",
        schemes: %w[https]),
      Entry.new("REDIS_POOL_SIZE", Group::Connections, "Redis pool size", Kind::Int, Storage::Database, Apply::Restart,
        "Connections per process to Redis.", default: "500", min: 1_i64, max: 5000_i64, worker: true),
      Entry.new("JOOBQUI_DB_POOL_SIZE", Group::Connections, "PostgreSQL pool size", Kind::Int, Storage::Database, Apply::Restart,
        "Maximum PostgreSQL connections per instance. Keep instances x this under the server's max_connections.", default: "20", min: 2_i64, max: 500_i64),
      Entry.new("JOOBQUI_DB_IDLE_POOL_SIZE", Group::Connections, "Idle PostgreSQL connections", Kind::Int, Storage::Database, Apply::Restart,
        "Idle connections kept (default 10, or the pool size when that is smaller).", min: 1_i64, max: 500_i64),

      # --- Access ------------------------------------------------------------------------------------------------
      Entry.new("JOOBQUI_SIGNUP", Group::Access, "Sign-up", Kind::Enum, Storage::Database, Apply::Restart,
        "Who may create an account: closed (admins make them), invite (a one-use invite code), or open (anyone who can reach the server; new accounts are viewers).",
        default: "closed", options: %w[closed invite open]),
      Entry.new("JOOBQUI_REQUIRE_EMAIL_VERIFICATION", Group::Access, "Confirm email on open sign-up", Kind::Bool, Storage::Database, Apply::Restart,
        "An account made by open sign-up stays inactive until the mailed link is followed. Needs mail and the public address.", default: "false"),
      Entry.new("JOOBQUI_SESSION_TTL_MINUTES", Group::Access, "Session lifetime (minutes)", Kind::Int, Storage::Database, Apply::Restart,
        "How long a console session lasts, counted from sign-in.", default: "60", min: 5_i64, max: 1440_i64),
      Entry.new("JOOBQUI_CLIENT_IP_HEADER", Group::Access, "Client address header", Kind::String, Storage::Database, Apply::Live,
        "The header your reverse proxy sets to the caller's address (such as X-Real-IP). Every rate limit counts clients by it. Set it only when clients cannot reach the server without the proxy." + LIVE_WEB),
      Entry.new("JOOBQUI_TRUSTED_PROXIES", Group::Access, "Proxies before the server", Kind::Int, Storage::Database, Apply::Live,
        "How many reverse proxies append to X-Forwarded-For, when that is the client address header: the caller is the entry that many places from the right. Ignored for a header that holds one address (Fly-Client-IP, X-Real-IP)." + LIVE_WEB, default: "1", min: 1_i64, max: 10_i64),
      Entry.new("JOOBQUI_API_TOKENS", Group::Access, "Environment API tokens", Kind::List, Storage::Database, Apply::Restart,
        "SHA-256 hashes of bearer tokens for scripts, each optionally :viewer, :operator (default) or :admin. Tokens made on the Access page need nothing here."),

      # --- Sign-in & SSO --------------------------------------------------------------------------------------------
      Entry.new("JOOBQUI_MFA_REQUIRED_ROLES", Group::SignIn, "Roles that need two-factor", Kind::List, Storage::Database, Apply::Restart,
        "Accounts with these roles enrol a second factor at their next sign-in and can do nothing else until they have.",
        options: %w[viewer operator admin]),
      Entry.new("JOOBQUI_MFA_SSO_EXEMPT", Group::SignIn, "Single sign-on skips two-factor", Kind::Bool, Storage::Database, Apply::Restart,
        "A single sign-on session does not have to enrol a local factor (the provider must enforce its own).", default: "false"),
      Entry.new("JOOBQUI_OIDC_ISSUER", Group::SignIn, "OpenID Connect issuer", Kind::Url, Storage::Database, Apply::Restart,
        "Setting it turns single sign-on on; the client id, secret and the public address are then required. Register the redirect URI <public address>/api/v1/auth/oidc/callback at the provider.",
        schemes: %w[https]),
      Entry.new("JOOBQUI_OIDC_CLIENT_ID", Group::SignIn, "Client id", Kind::String, Storage::Database, Apply::Restart, "The client id the provider gave this server."),
      Entry.new("JOOBQUI_OIDC_CLIENT_SECRET", Group::SignIn, "Client secret", Kind::Secret, Storage::Database, Apply::Restart, "The client secret the provider gave this server."),
      Entry.new("JOOBQUI_OIDC_NAME", Group::SignIn, "Button label", Kind::String, Storage::Database, Apply::Restart,
        "The sign-in button reads \"Sign in with <name>\" (40 characters).", default: "Single sign-on"),
      Entry.new("JOOBQUI_OIDC_SCOPES", Group::SignIn, "Scopes", Kind::String, Storage::Database, Apply::Restart,
        "Scopes asked for; must include openid.", default: "openid email profile"),
      Entry.new("JOOBQUI_OIDC_GROUPS_CLAIM", Group::SignIn, "Groups claim", Kind::String, Storage::Database, Apply::Restart,
        "The ID-token claim that lists the person's groups.", default: "groups"),
      Entry.new("JOOBQUI_OIDC_ROLE_MAP", Group::SignIn, "Role map", Kind::List, Storage::Database, Apply::Restart,
        "group=role pairs, highest role wins; *=role is everyone else. With no match and no *, the person is refused."),
      Entry.new("JOOBQUI_OIDC_ALLOWED_DOMAINS", Group::SignIn, "Allowed email domains", Kind::List, Storage::Database, Apply::Restart,
        "Only these email domains may sign in. Empty: any."),
      Entry.new("JOOBQUI_OIDC_AUTO_CREATE", Group::SignIn, "Create accounts on first sign-in", Kind::Bool, Storage::Database, Apply::Restart,
        "Off: only accounts that already exist can sign in with the provider.", default: "true"),
      Entry.new("JOOBQUI_OIDC_LINK_BY_EMAIL", Group::SignIn, "Link by email", Kind::Bool, Storage::Database, Apply::Restart,
        "Link a first sign-in to an existing account with the same confirmed email. Risky: whoever controls that address at the provider gets the account.", default: "false"),
      Entry.new("JOOBQUI_OIDC_ONLY", Group::SignIn, "Single sign-on only", Kind::Bool, Storage::Database, Apply::Restart,
        "Passwords work for admins only (the way back in if the provider is down).", default: "false"),

      # --- Mail: read for every message sent, so live ---------------------------------------------------------------
      Entry.new("SMTP_HOST", Group::Mail, "SMTP host", Kind::String, Storage::Database, Apply::Live,
        "Mail server for password resets, confirmations and email alert channels. STARTTLS on the submission port is the only mode." + LIVE_WEB),
      Entry.new("SMTP_PORT", Group::Mail, "SMTP port", Kind::Int, Storage::Database, Apply::Live, "Submission port." + LIVE_WEB, default: "587", min: 1_i64, max: 65535_i64),
      Entry.new("SMTP_USERNAME", Group::Mail, "SMTP user", Kind::String, Storage::Database, Apply::Live, "Mail is sent only with a user name." + LIVE_WEB),
      Entry.new("SMTP_PASSWORD", Group::Mail, "SMTP password", Kind::Secret, Storage::Database, Apply::Live, "Password of the SMTP user." + LIVE_WEB),
      Entry.new("SMTP_FROM", Group::Mail, "From address", Kind::String, Storage::Database, Apply::Live, "The sender address. Empty: the SMTP user when it is an address, else noreply@ the SMTP host." + LIVE_WEB),
      Entry.new("SMTP_FROM_NAME", Group::Mail, "From name", Kind::String, Storage::Database, Apply::Live, "The sender name." + LIVE_WEB, default: "JoobQ"),

      # --- Security -----------------------------------------------------------------------------------------------
      Entry.new("JOOBQUI_SDK_TOKEN", Group::Security, "SDK gateway token", Kind::Secret, Storage::Database, Apply::Live,
        "The bearer token every SDK worker and producer sends to /api/v1/sdk/*. Unset, the gateway answers 503. Changing it stops the workers that still send the old one." + LIVE_WEB),
      Entry.new("JOOBQUI_SDK_MIN_VERSION", Group::Security, "Oldest SDK served", Kind::String, Storage::Database, Apply::Live,
        "X.Y.Z: an SDK that names an older version in X-JoobQ-SDK is refused with 426 sdk_too_old. Empty: every SDK is served (older ones are only logged). SDKs that send no version are always served. Upgrade or drain the workers first: a refused worker cannot complete, fail or heartbeat its tasks, so they expire and run again. Raise it only on a minor release." + LIVE_WEB),
      Entry.new("JOOBQUI_ALLOW_ENV_TOKEN_ADMIN", Group::Security, "Environment admin tokens manage access", Kind::Bool, Storage::Database, Apply::Live,
        "Lets an admin token from the environment create tokens and change or erase users. A risk: leave it off unless you need it." + LIVE_WEB, default: "false"),
      Entry.new("JOOBQUI_ALLOW_PLAINTEXT_PAYLOADS", Group::Security, "Run unsealed encrypted-class jobs", Kind::Bool, Storage::Database, Apply::Restart,
        "Let a worker run an encrypted-class job stored in plain text. Turn on only while draining jobs written before encryption.", default: "false", worker: true),

      # --- Retention ----------------------------------------------------------------------------------------------
      Entry.new("JOOBQUI_AUDIT_RETENTION_DAYS", Group::Retention, "Audit events kept (days)", Kind::Int, Storage::Database, Apply::Restart,
        "Purged at start and then daily. At least 30 days from the console (the environment may set less).", default: "365", min: 30_i64, max: 36500_i64),
      Entry.new("JOOBQUI_DLQ_RETENTION_DAYS", Group::Retention, "Dead letters kept (days)", Kind::Int, Storage::Database, Apply::Restart,
        "Empty or 0 keeps them for ever.", min: 0_i64, max: 36500_i64),
      Entry.new("JOOBQUI_WORKFLOW_RETENTION_DAYS", Group::Retention, "Finished workflows kept (days)", Kind::Int, Storage::Database, Apply::Restart,
        "Empty or 0 keeps them for ever. Deleted runs cannot be restored; open runs are never deleted.", min: 0_i64, max: 36500_i64),
      Entry.new("JOOBQUI_RETENTION_BATCH", Group::Retention, "Removed per step", Kind::Int, Storage::Database, Apply::Restart,
        "Dead letters removed per step.", default: "500", min: 1_i64, max: 5000_i64),
      Entry.new("JOOBQUI_RETENTION_INTERVAL_MINUTES", Group::Retention, "Minutes between passes", Kind::Int, Storage::Database, Apply::Restart,
        "How often retention runs.", default: "60", min: 1_i64, max: 1440_i64),
      Entry.new("JOOBQUI_WORKFLOW_ARCHIVE_MAX_RUNS", Group::Retention, "Archived runs kept", Kind::Int, Storage::Database, Apply::Restart,
        "Oldest archived runs are dropped beyond this many.", default: "50000", min: 1_i64, max: 200000_i64),
      Entry.new("JOOBQUI_WORKFLOW_ARCHIVE_MAX_BYTES", Group::Retention, "Largest run archived (bytes)", Kind::Int, Storage::Database, Apply::Restart,
        "A bigger run is not archived and stays in Redis.", default: "16777216", min: 65536_i64, max: 67108864_i64),
      Entry.new("JOOBQUI_WORKFLOW_ARCHIVE_REDACT", Group::Retention, "Redact the archive", Kind::Bool, Storage::Database, Apply::Restart,
        "Mask secret-looking keys and keep no payloads in archived runs (such an archive cannot be replayed).", default: "true"),

      # --- Workflows ----------------------------------------------------------------------------------------------
      Entry.new("JOOBQUI_WORKFLOW_SCHEDULER", Group::Workflows, "Fire workflow schedules here", Kind::Bool, Storage::Database, Apply::Restart,
        "The web process also fires workflow schedules (safe next to workers: one process leads).", default: "false"),
      Entry.new("JOOBQUI_WORKFLOW_ATTRIBUTES", Group::Workflows, "Search attributes", Kind::List, Storage::Database, Apply::Restart,
        "name:type pairs registered at start (types keyword, int, float, bool, time)."),

      # --- Alerts -------------------------------------------------------------------------------------------------
      Entry.new("JOOBQUI_ALERT_NOTIFICATIONS", Group::Alerts, "Send alert notifications", Kind::Enum, Storage::Database, Apply::Restart,
        "off stops the instances from sending alert notifications; rules are still evaluated.", default: "on", options: %w[on off]),

      # --- Audit streaming ----------------------------------------------------------------------------------------
      Entry.new("JOOBQUI_SIEM_URL", Group::Audit, "SIEM address", Kind::Url, Storage::Database, Apply::Live,
        "The https address the audit log is streamed to, one JSON object per line. Enterprise only." + LIVE_WEB,
        schemes: %w[https]),
      Entry.new("JOOBQUI_SIEM_TOKEN", Group::Audit, "SIEM token", Kind::Secret, Storage::Database, Apply::Live,
        "The bearer token sent to the SIEM address. Write-only: it is never shown again." + LIVE_WEB),
      Entry.new("JOOBQUI_SIEM_MAX_BACKLOG", Group::Audit, "SIEM backlog limit (events)", Kind::Int, Storage::Database, Apply::Restart,
        "The most unsent events kept for the SIEM; above it the oldest unsent events are dropped (lowering it drops the excess at the next start), counted in Redis under joobqui:siem:dropped.", default: "100000", min: 1000_i64, max: 10_000_000_i64),

      # --- Runtime ------------------------------------------------------------------------------------------------
      Entry.new("JOOBQUI_STREAM_PING_SECONDS", Group::Runtime, "Live stream check (seconds)", Kind::Int, Storage::Database, Apply::Restart,
        "How often the live stream checks that a connection's session is still valid.", default: "25", min: 1_i64, max: 3600_i64),
      Entry.new("JOOBQUI_BOOT_WAIT_SECONDS", Group::Runtime, "Start-up wait (seconds)", Kind::Int, Storage::Database, Apply::Restart,
        "How long start-up waits for PostgreSQL and Redis before it gives up.", default: "60", min: 0_i64, max: 3600_i64, worker: true),
    ]

    # Names read in `src/` that the console does not edit, by reason.
    EXEMPT = {
      # What the server makes or needs before anything else: changing them here would lock the data out.
      "bootstrap" => %w[JOOBQUI_DATA_DIR JOOBQUI_BOOTSTRAP_KEY JOOBQUI_SETUP JOOBQUI_SETUP_SUGGEST_REDIS_URL JOOBQUI_SETUP_SUGGEST_DATABASE_URL
        JOOBQUI_ENROLLMENT_TOKEN JOOBQUI_URL JOOBQUI_JOIN_TOKEN SESSION_SECRET
        JOOBQUI_SECRETS_KEY JOOBQUI_PAYLOAD_KEYS JOOBQUI_PAYLOAD_KEY JOOBQ_PAYLOAD_KEYS JOOBQ_PAYLOAD_KEY],
      # Development and CI only, never offered in the console.
      "development" => %w[JOOBQUI_PORTAL_URL JOOBQUI_OIDC_ALLOW_PRIVATE_HOSTS JOOBQUI_ALLOW_PRIVATE_WEBHOOKS
        JOOBQUI_LICENSE_DEV_BYPASS JOOBQUI_LICENSE_PUBLIC_KEYS JOOBQUI_LICENSE_PUBLIC_KEYS_FILE JOOBQ_PRO_PUBLIC_KEYS
        JOOBQUI_POLL_PEEK],
      # Read by a command-line task, the runtime, a library, or only meaningful in the environment.
      "environment" => %w[JOOBQUI_ACCOUNT_PASSWORD USER LOGNAME FLY_APP_NAME JOOBQ_CONFIG_FILE JOOBQ_CONFIG_PATH
        JOOBQ_PRO_LICENSE JOOBQ_PRO_LICENSE_FILE JOOBQ_PRO_BUILD_ID REDIS_POOL_TIMEOUT JOOBQUI_DB_CHECKOUT_TIMEOUT
        JOOBQUI_API_TOKEN JOOBQUI_API_TOKEN_ROLE JOOBQUI_SESSION_IDLE SSL_CERT SSL_KEY CRYSTAL_WORKERS],
      # Decided by the process, the image or the disk it runs on, so not shown in the console: the listen address, the
      # environment names, the log level, and the two directories (from a browser a path could point at the data volume).
      "process" => %w[HOST PORT CRYSTAL_ENV JOOBQ_ENV LOG_LEVEL JOOBQUI_UI_DIR JOOBQUI_WORKFLOW_ARCHIVE_DIR],
      # Sent to the portal when the server connects (the setup page, the enrollment): the portal's list of servers, not a
      # setting of this one.
      "portal" => %w[JOOBQUI_DEPLOYMENT_NAME],
      # The SaaS control plane and the licence portal, not a self-hosted server.
      "control_plane" => %w[JOOBQUI_AUTH_MODE JOOBQUI_AUTH_ISSUE JOOBQUI_AUTH_ISSUER JOOBQUI_AUTH_KEY_ID
        JOOBQUI_AUTH_PUBLIC_KEYS JOOBQUI_AUTH_SIGNING_KEY JOOBQUI_BOOTSTRAP_PASSWORD JOOBQUI_ENCRYPTION_KEYS
        JOOBQUI_METRICS_TOKEN JOOBQUI_RESET_PASSWORD JOOBQUI_REVOKE_TOKEN JOOBQUI_BILLING_GRACE_DAYS
        JOOBQUI_INSTANCE_LIMIT_ENFORCE JOOBQUI_PRO_KEY_TTL_DAYS JOOBQUI_PUBLIC_ORIGIN JOOBQUI_REQUEST_LOG
        JOOBQUI_SLOW_REQUEST_MS JOOBQUI_SELF_HOSTED_MAX_DEPLOYMENTS JOOBQUI_SIGNUP_POLICY JOOBQUI_CHECKOUT_MODE JOOBQUI_SSO_PROVIDERS_FILE
        JOOBQUI_MAIL_POSTAL_ADDRESS
        JOOBQUI_STRIPE_PRO_MONTHLY_PRICE JOOBQUI_STRIPE_PRO_YEARLY_PRICE JOOBQUI_STRIPE_ENTERPRISE_YEARLY_PRICE
        JOOBQUI_STRIPE_PRO_EXTRA_DEPLOYMENT_MONTHLY_PRICE JOOBQUI_STRIPE_PRO_EXTRA_DEPLOYMENT_YEARLY_PRICE
        JOOBQUI_STRIPE_LIVE_MODE JOOBQUI_STRIPE_HOSTED_DOMAIN JOOBQUI_STRIPE_TERMS_CONSENT JOOBQUI_STRIPE_SECRET_KEY JOOBQUI_STRIPE_WEBHOOK_SECRET
        JOOBQUI_STRIPE_SELF_HOSTED_PRICE JOOBQUI_STRIPE_STARTER_PRICE JOOBQUI_STRIPE_TEAM_PRICE JOOBQUI_STRIPE_ENTERPRISE_PRICE
        JOOBQ_PRO_LICENSE_SIGNING_KEY JOOBQ_PRO_LICENSE_SIGNING_KEY_FILE JOOBQ_PRO_LICENSE_SIGNING_KID],
    }

    BY_NAME = ENTRIES.to_h { |entry| {entry.name, entry} }

    def self.[]?(name : String) : Entry?
      BY_NAME[name]?
    end

    def self.exempt?(name : String) : Bool
      EXEMPT.each_value.any?(&.includes?(name))
    end

    def self.names(store : Storage) : Array(String)
      ENTRIES.select { |entry| entry.store == store }.map(&.name)
    end

    # What a worker that joined by token is sent besides the catalogued `worker` settings: the job payload keys (every
    # name one is read from) and the Redis pool timeout. Never the secrets of the web process itself (`NEVER_TO_WORKERS`).
    WORKER_EXTRA = %w[JOOBQUI_PAYLOAD_KEYS JOOBQUI_PAYLOAD_KEY JOOBQ_PAYLOAD_KEYS JOOBQ_PAYLOAD_KEY REDIS_POOL_TIMEOUT]

    # Names a join bundle must never hold: the keys of sessions and sealed secrets, the database, the bootstrap file's key.
    NEVER_TO_WORKERS = %w[SESSION_SECRET JOOBQUI_SECRETS_KEY DATABASE_URL JOOBQUI_BOOTSTRAP_KEY JOOBQUI_ENROLLMENT_TOKEN
      JOOBQUI_JOIN_TOKEN JOOBQUI_SDK_TOKEN JOOBQUI_API_TOKENS JOOBQUI_LICENSE_PUBLIC_KEYS JOOBQUI_LICENSE_PUBLIC_KEYS_FILE
      JOOBQ_PRO_PUBLIC_KEYS JOOBQ_PRO_LICENSE JOOBQ_PRO_LICENSE_FILE JOOBQUI_SIEM_TOKEN]

    # Every name a join bundle may carry, in the order it is sent; a worker applies no other name from it.
    def self.worker_names : Array(String)
      (ENTRIES.select(&.worker).map(&.name) + WORKER_EXTRA) - NEVER_TO_WORKERS
    end

    DOCUMENT_PATH = "docs/reference-data/settings.json"

    # The catalogue as the documentation's configuration reference reads it: `joobqui-selfhosted settings:catalog --json`
    # prints it, and it is committed as `DOCUMENT_PATH` (`spec/settings/catalog_spec.cr` fails when that copy is stale).
    # Names and wording only: no value of this server.
    def self.document : String
      JSON.build(2) do |json|
        json.object do
          json.field "v", 1
          json.field "source", "src/services/settings/catalog.cr (joobqui-selfhosted settings:catalog --json)"
          json.field "groups" do
            json.array do
              Group.values.each do |group|
                json.object do
                  json.field "id", group.wire
                  json.field "label", group.label
                end
              end
            end
          end
          json.field "settings" do
            json.array do
              ENTRIES.each do |entry|
                json.object do
                  json.field "name", entry.name
                  json.field "group", entry.group.wire
                  json.field "label", entry.label
                  json.field "kind", entry.kind.wire
                  json.field "store", entry.store.to_s.downcase
                  json.field "apply", entry.apply.to_s.downcase
                  json.field "secret", entry.secret?
                  json.field "worker", worker_names.includes?(entry.name)
                  json.field "default", entry.default
                  json.field "min", entry.min if entry.min
                  json.field "max", entry.max if entry.max
                  json.field "options", entry.options unless entry.options.empty?
                  json.field "help", entry.help
                end
              end
            end
          end
        end
      end + "\n"
    end

    def self.live_names : Array(String)
      ENTRIES.select { |entry| entry.live? && entry.editable? }.map(&.name)
    end

    HOSTS    = %w[REDIS_HOST SMTP_HOST]
    HOST     = /\A(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*|\[?[0-9A-Fa-f:.]+\]?)\z/
    HEADERS  = %w[JOOBQUI_CLIENT_IP_HEADER]
    VERSIONS = %w[JOOBQUI_SDK_MIN_VERSION]
    # One entry of JOOBQUI_API_TOKENS: the token's SHA-256, never the token.
    TOKEN_HASH = /\A[0-9a-fA-F]{64}(?::(?:viewer|operator|admin))?\z/
    # An HTTP field name (RFC 9110 token), narrowed to what proxies use.
    HEADER = /\A[A-Za-z0-9][A-Za-z0-9-]{0,63}\z/

    MAX_TEXT   =  500
    MAX_SECRET = 4096

    # The value as it is stored: trimmed and in its canonical form (`true`/`false`, a whole number, items joined by
    # commas). Raises `Invalid` with a message that names the rule, never the value.
    def self.normalize(entry : Entry, raw : String) : String
      text = raw.strip
      raise Invalid.new("must not be empty (clear it to use the default)") if text.empty?
      raise Invalid.new("must be one line, without control characters") if text.each_char.any?(&.control?)
      case entry.kind
      in .bool?
        case text.downcase
        when "true", "1", "yes", "on"  then "true"
        when "false", "0", "no", "off" then "false"
        else                                raise Invalid.new("must be true or false")
        end
      in .int?
        number = text.to_i64? || raise Invalid.new("must be a whole number")
        if (min = entry.min) && number < min || (max = entry.max) && number > max
          raise Invalid.new("must be from #{entry.min} to #{entry.max}")
        end
        number.to_s
      in .enum?
        word = text.downcase
        raise Invalid.new("must be one of #{entry.options.join(", ")}") unless entry.options.includes?(word)
        word
      in .url?
        url(entry, text)
      in .secret?
        raise Invalid.new("is too long") if text.bytesize > MAX_SECRET
        entry.schemes ? url(entry, text) : text
      in .list?
        items = text.split(',').map(&.strip).reject(&.empty?)
        raise Invalid.new("must list at least one item (clear it to use the default)") if items.empty?
        if entry.name == "JOOBQUI_API_TOKENS" && !items.all? { |item| TOKEN_HASH.matches?(item) }
          raise Invalid.new("items must be SHA-256 hashes (64 hex digits), each optionally :viewer, :operator or :admin; never the tokens themselves")
        end
        unless entry.options.empty?
          items = items.map(&.downcase)
          raise Invalid.new("items must be among #{entry.options.join(", ")}") unless items.all? { |item| entry.options.includes?(item) }
        end
        joined = items.uniq.join(",")
        raise Invalid.new("is too long") if joined.size > MAX_TEXT * 4
        joined
      in .string?
        raise Invalid.new("must be at most #{MAX_TEXT} characters") if text.size > MAX_TEXT
        raise Invalid.new("must be a host name or an IP address") if HOSTS.includes?(entry.name) && !HOST.matches?(text)
        raise Invalid.new("must be an HTTP header name (letters, digits and - only)") if HEADERS.includes?(entry.name) && !HEADER.matches?(text)
        raise Invalid.new("must be a version X.Y.Z (numbers only)") if VERSIONS.includes?(entry.name) && !Api::SdkVersion.version?(text)
        text
      end
    end

    private def self.url(entry : Entry, text : String) : String
      schemes = entry.schemes || %w[https http]
      uri = URI.parse(text) rescue nil
      unless uri && uri.scheme.try(&.downcase).in?(schemes) && (uri.scheme == "unix" || !uri.host.presence.nil?)
        raise Invalid.new("must be a #{schemes.map { |scheme| "#{scheme}://" }.join(" or ")} address")
      end
      if entry.name == "JOOBQUI_PUBLIC_URL"
        raise Invalid.new("must be only the scheme and host (and port), without a path") unless uri.path.in?("", "/") && uri.query.nil? && uri.user.nil?
        return text.rstrip('/')
      end
      if entry.name == "JOOBQUI_SIEM_URL"
        raise Invalid.new("must be an address without a query string or fragment (the token goes in its own field)") unless uri.query.nil? && uri.fragment.nil?
      end
      text
    end
  end
end
