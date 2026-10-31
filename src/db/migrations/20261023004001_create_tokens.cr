require "cql"

module JoobQUI::Migrations
  class CreateTokens < CQL::Migration(20261023004001_i64)
    def up
      schema.table :tokens do
        primary :id, Int64
        varchar :name, size: 100
        varchar :token_hash, size: 64, unique: true
        varchar :role, size: 20
        varchar :created_by, size: 255
        timestamp :created_at
        timestamp :expires_at, null: true
        timestamp :last_used_at, null: true
        timestamp :revoked_at, null: true
      end
      schema.tokens.create!
    end

    def down
      raise CQL::Migrator::Error.new("Historical migration CreateTokens is irreversible; restore a database backup")
    end
  end
end
