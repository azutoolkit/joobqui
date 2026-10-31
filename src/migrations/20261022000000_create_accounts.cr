module JoobQUI::Migrations
  class CreateAccounts < CQL::Migration(20261022000000)
    include JoobQUI::DatabaseMigrations::ForwardOnly

    def up
      schema.exec <<-SQL
        CREATE TABLE IF NOT EXISTS accounts (
          id BIGSERIAL PRIMARY KEY, email VARCHAR(255) NOT NULL UNIQUE,
          password_hash VARCHAR(255) NOT NULL, username VARCHAR(100) NOT NULL,
          active BOOLEAN NOT NULL DEFAULT false,
          created_at TIMESTAMP NOT NULL DEFAULT now(), updated_at TIMESTAMP NOT NULL DEFAULT now()
        )
        SQL
    end
  end
end
