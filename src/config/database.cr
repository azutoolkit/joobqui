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
    max = env["JOOBQUI_DB_POOL_SIZE"]?.try(&.to_i?).try { |n| n.clamp(2, 500) } || 20 # reserve capacity for concurrent requests; migrations borrow one connection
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

  # The other tables (notification_channels, audit_events, tokens, mfa_recovery_codes) are made by the migrations in
  # src/migrations only, so a new install and an upgraded one get the same definitions: the schema DSL has no
  # TIMESTAMPTZ default now(), no foreign keys, and no names for its indexes, so a copy here drifted from (and duplicated
  # the indexes of) the migrations. `accounts` is declared here for model metadata; CQL migrations create it too. Later
  # columns are added by migrations too, and kept here for the model's sake.
end
