require "pg"
require "cql"

module JoobQUI
  # crystal-db's pool defaults are unbounded (any number of connections) with one idle, which a burst turns into a
  # connection storm and then into a pile of reconnects. `DATABASE_URL` is given these limits unless its query string
  # already sets them; `JOOBQUI_DB_POOL_SIZE`, `JOOBQUI_DB_IDLE_POOL_SIZE` and `JOOBQUI_DB_CHECKOUT_TIMEOUT` (seconds) change the
  # defaults. A value in the URL wins.
  def self.database_url(env = ENV) : String
    url = env["DATABASE_URL"]
    uri = URI.parse(url)
    params = uri.query_params
    max = env["JOOBQUI_DB_POOL_SIZE"]?.try(&.to_i?).try { |n| n.clamp(2, 500) } || 20 # two: a migration holds one while building on another
    idle = env["JOOBQUI_DB_IDLE_POOL_SIZE"]?.try(&.to_i?).try { |n| n.clamp(1, 500) } || Math.min(max, 10)
    wait = env["JOOBQUI_DB_CHECKOUT_TIMEOUT"]?.try(&.to_f?).try { |n| n.clamp(0.1, 300.0) } || 5.0
    {"max_pool_size" => max.to_s, "max_idle_pool_size" => idle.to_s, "initial_pool_size" => "1", "checkout_timeout" => wait.to_s}.each do |name, value|
      params[name] = value unless params.has_key?(name)
    end
    uri.query = params.to_s
    uri.to_s
  end
end

JOOBQ_DB = CQL::Schema.define(
  :joobqui_db,
  adapter: CQL::Adapter::Postgres,
  uri: JoobQUI.database_url,
) do
  table :accounts do
    primary :id, Int64
    varchar :email, size: 255, unique: true
    varchar :password_hash, size: 255
    varchar :username, size: 100
    boolean :active, default: false
    boolean :email_verified, default: true
    varchar :role, size: 20, default: "viewer"
    # An admin set the role by hand: single sign-on no longer changes it from the provider's groups.
    boolean :role_locked, default: false
    # Who the single sign-on provider says this is (issuer and subject, unique together: see the migration).
    varchar :oidc_issuer, size: 500, null: true
    varchar :oidc_subject, size: 255, null: true
    # The second factor: the TOTP secret (sealed), whether it is on, the newest step accepted. Recovery codes are below.
    text :mfa_secret, null: true
    boolean :mfa_enabled, default: false
    bigint :mfa_last_step, null: true
    timestamps
  end

  # Mapping metadata for migration-managed tables. migrate! builds only accounts;
  # SQL migrations remain authoritative for constraints, indexes and defaults.
  table :tokens do
    primary :id, Int64
    varchar :name, size: 100
    varchar :token_hash, size: 64
    varchar :role, size: 20
    varchar :created_by, size: 255
    bigint :created_by_account_id, null: true
    column :created_at, Time
    column :expires_at, Time, null: true
    column :last_used_at, Time, null: true
    column :revoked_at, Time, null: true
  end

  table :mfa_recovery_codes do
    primary :id, Int64
    bigint :account_id
    varchar :code_hash, size: 64
    column :used_at, Time, null: true
    column :created_at, Time
  end

  table :audit_events do
    primary :id, Int64
    column :occurred_at, Time
    varchar :actor, size: 255
    varchar :role, size: 20
    varchar :client, size: 64
    varchar :action, size: 100
    varchar :target, size: 500
    varchar :detail, size: 255, null: true
    varchar :outcome, size: 20
    varchar :request_id, size: 64
  end

  table :notification_channels do
    primary :id, Int64
    varchar :name, size: 80
    varchar :kind, size: 20
    boolean :enabled
    varchar :min_severity, size: 20
    varchar :email, size: 254, null: true
    text :url_sealed, null: true
    text :secret_sealed, null: true
    column :created_at, Time
    column :updated_at, Time
  end
end
