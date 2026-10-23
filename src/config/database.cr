require "pg"
require "cql"

JOOBQ_DB = CQL::Schema.define(
  :joobqui_db,
  adapter: CQL::Adapter::Postgres,
  uri: ENV["DATABASE_URL"],
) do
  table :accounts do
    primary :id, Int64
    varchar :email, size: 255, unique: true
    varchar :password_hash, size: 255
    varchar :username, size: 100
    boolean :active, default: false
    boolean :email_verified, default: true
    varchar :role, size: 20, default: "viewer"
    timestamps
  end

  table :notification_channels do
    primary :id, Int64
    varchar :name, size: 80
    varchar :kind, size: 20
    boolean :enabled, default: true
    varchar :min_severity, size: 20, default: "info"
    varchar :email, size: 254, null: true
    text :url_sealed, null: true
    text :secret_sealed, null: true
    timestamps
  end

  # Append-only: rows are added, and only retention removes them (see `Api::AuditLog`).
  table :audit_events do
    primary :id, Int64
    timestamp :occurred_at, index: true
    varchar :actor, size: 255, index: true
    varchar :role, size: 20, default: ""
    varchar :client, size: 64
    varchar :action, size: 100, index: true
    varchar :target, size: 500
    varchar :detail, size: 255, null: true
    varchar :outcome, size: 20
    varchar :request_id, size: 64
  end

  # API tokens admins create; only the SHA-256 hash of a token is kept.
  table :tokens do
    primary :id, Int64
    varchar :name, size: 100
    varchar :token_hash, size: 64, unique: true
    varchar :role, size: 20
    varchar :created_by, size: 255
    bigint :created_by_account_id, null: true
    timestamp :created_at
    timestamp :expires_at, null: true
    timestamp :last_used_at, null: true
    timestamp :revoked_at, null: true
  end
end
