module JoobQUI::ControlPlane::Migrations
  class SharedPasswordPolicy < CQL::Migration(20261031000005)
    include JoobQUI::DatabaseMigrations::ForwardOnly

    def up
      schema.exec <<-SQL
        ALTER TABLE accounts ADD COLUMN IF NOT EXISTS mfa_enabled BOOLEAN NOT NULL DEFAULT false
        SQL
      schema.exec <<-SQL
        ALTER TABLE accounts ADD COLUMN IF NOT EXISTS email_verified BOOLEAN NOT NULL DEFAULT true
        SQL
    end
  end
end
