module JoobQUI::ControlPlane::Migrations
  class TenantJobApi < CQL::Migration(20261031000001)
    include JoobQUI::DatabaseMigrations::ForwardOnly

    def up
      schema.exec <<-SQL
        CREATE TABLE IF NOT EXISTS control_tokens (
          token_hash TEXT PRIMARY KEY CHECK (length(token_hash)=64),
          organization_id UUID NOT NULL, account_id BIGINT NOT NULL,
          environment_id UUID, expires_at TIMESTAMPTZ, revoked_at TIMESTAMPTZ,
          created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
          FOREIGN KEY (organization_id,account_id) REFERENCES organization_memberships(organization_id,account_id),
          FOREIGN KEY (organization_id,environment_id) REFERENCES environments(organization_id,id)
        )
        SQL
      schema.exec <<-SQL
        CREATE INDEX IF NOT EXISTS control_sessions_account ON control_sessions(account_id)
        SQL
      schema.exec <<-SQL
        CREATE INDEX IF NOT EXISTS control_tokens_account ON control_tokens(account_id)
        SQL
    end
  end
end
