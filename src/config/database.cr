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
end
