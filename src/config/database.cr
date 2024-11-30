require "pg"
require "cql"

JOOBQ_DB = CQL::Schema.define(
  :joobqui_db,
  adapter: CQL::Adapter::Postgres,
  uri: ENV["JOOBQUI_DB_URL"],
) do
  table :accounts do
    primary :id, Int64
    varchar :email, size: 255, unique: true
    varchar :password_hash, size: 255
    varchar :username, size: 100
    boolean :active, default: false
    timestamps
  end
end
