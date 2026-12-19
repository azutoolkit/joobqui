JOOBQ_DB = CQL::Schema.define(
  :joobqui_db,
  adapter: CQL::Adapter::Postgres,
  uri: JoobQUI.database_configured? ? JoobQUI.database_url : nil,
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
    text :mfa_secret, null: true, sql_type: :text
    boolean :mfa_enabled, default: false
    bigint :mfa_last_step, null: true
    timestamps
  end

  # Current table mappings. Versioned migrations create and alter the database;
  # PostgreSQL-specific constraints and expression indexes are declared there.
  table :tokens do
    primary :id, Int64
    varchar :name, size: 100
    varchar :token_hash, size: 64, unique: true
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
    column :used_at, Time, null: true, sql_type: :timestamptz
    column :created_at, Time, sql_type: :timestamptz
    foreign_key :account_id, references: :accounts, on_delete: :cascade
    index [:account_id, :code_hash], unique: true, name: "mfa_recovery_codes_account_hash"
  end

  table :audit_events do
    primary :id, Int64
    column :occurred_at, Time
    varchar :actor, size: 255
    varchar :role, size: 20, default: ""
    varchar :client, size: 64
    varchar :action, size: 100
    varchar :target, size: 500
    varchar :detail, size: 255, null: true
    varchar :outcome, size: 20
    varchar :request_id, size: 64
    index [:occurred_at], name: "idx_audit_events_occurred_at"
    index [:actor], name: "idx_audit_events_actor"
    index [:action], name: "idx_audit_events_action"
  end

  table :notification_channels do
    primary :id, Int64
    varchar :name, size: 80
    varchar :kind, size: 20
    boolean :enabled, default: true
    varchar :min_severity, size: 20, default: "info"
    varchar :email, size: 254, null: true
    text :url_sealed, null: true, sql_type: :text
    text :secret_sealed, null: true, sql_type: :text
    column :created_at, Time, sql_type: :timestamptz
    column :updated_at, Time, sql_type: :timestamptz
  end

  # Settings saved in the console (see db/migrations/20261108100001_create_settings.cr).
  table :settings do
    primary :name, String, auto_increment: false, sql_type: :text
    text :value, sql_type: :text
    column :updated_at, Time, sql_type: :timestamptz
    varchar :updated_by, size: 255
  end

  # Join tokens of `--worker` processes (see db/migrations/20261109100001_create_worker_join_tokens.cr).
  table :worker_join_tokens do
    primary :id, Int64
    varchar :name, size: 100
    varchar :token_hash, size: 64, unique: true
    varchar :hint, size: 16
    varchar :created_by, size: 255
    column :created_at, Time, sql_type: :timestamptz
    column :expires_at, Time, null: true, sql_type: :timestamptz
    column :last_used_at, Time, null: true, sql_type: :timestamptz
    varchar :last_used_from, size: 64, null: true
    column :revoked_at, Time, null: true, sql_type: :timestamptz
  end

  # Unused: every database has it (see db/migrations/20261031000009_authly_request_replays.cr), so it stays mapped.
  table :authly_request_replays do
    primary :key_hash, String, auto_increment: false, sql_type: :text
    timestamp :expires_at, sql_type: :timestamptz
    index [:expires_at], name: "authly_request_replays_expiry"
  end
end
