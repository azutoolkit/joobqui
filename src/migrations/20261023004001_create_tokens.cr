module JoobQUI::Migrations
  # API tokens made by admins. This migration creates the table, on a new install and on an older database alike.
  class CreateTokens < CQL::Migration(20261023004001)
    include JoobQUI::DatabaseMigrations::ForwardOnly

    def up
      [
        "CREATE TABLE IF NOT EXISTS tokens (id BIGSERIAL PRIMARY KEY, name VARCHAR(100) NOT NULL, token_hash VARCHAR(64) NOT NULL UNIQUE, " \
        "role VARCHAR(20) NOT NULL, created_by VARCHAR(255) NOT NULL, created_at TIMESTAMP NOT NULL, expires_at TIMESTAMP, " \
        "last_used_at TIMESTAMP, revoked_at TIMESTAMP)",
      ].each { |sql| schema.exec(sql) }
    end
  end
end
