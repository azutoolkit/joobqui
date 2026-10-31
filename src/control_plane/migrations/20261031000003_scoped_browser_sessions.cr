module JoobQUI::ControlPlane::Migrations
  class ScopedBrowserSessions < CQL::Migration(20261031000003)
    include JoobQUI::DatabaseMigrations::ForwardOnly

    def up
      schema.exec <<-SQL
        CREATE TABLE IF NOT EXISTS control_browser_sessions (token_hash TEXT PRIMARY KEY CHECK (length(token_hash)=64), source_token_hash TEXT NOT NULL CHECK (length(source_token_hash)=64), account_id BIGINT NOT NULL REFERENCES accounts(id), organization_id UUID REFERENCES organizations(id), environment_id UUID, expires_at TIMESTAMPTZ NOT NULL, revoked_at TIMESTAMPTZ, CHECK (environment_id IS NULL OR organization_id IS NOT NULL), FOREIGN KEY (organization_id,environment_id) REFERENCES environments(organization_id,id))
        SQL
      schema.exec <<-SQL
        CREATE INDEX IF NOT EXISTS browser_session_expiry ON control_browser_sessions(expires_at)
        SQL
    end
  end
end
