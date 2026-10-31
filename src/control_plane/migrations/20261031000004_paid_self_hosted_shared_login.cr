module JoobQUI::ControlPlane::Migrations
  class PaidSelfHostedSharedLogin < CQL::Migration(20261031000004)
    include JoobQUI::DatabaseMigrations::ForwardOnly

    def up
      schema.exec <<-SQL
        CREATE TABLE IF NOT EXISTS billing_accounts (
         organization_id UUID PRIMARY KEY REFERENCES organizations(id),
         customer_id TEXT NOT NULL UNIQUE, subscription_id TEXT UNIQUE,
         state TEXT NOT NULL DEFAULT 'unverified', paid_until TIMESTAMPTZ,
         verified_at TIMESTAMPTZ, financial_hold BOOLEAN NOT NULL DEFAULT false
        )
        SQL
      schema.exec <<-SQL
        CREATE TABLE IF NOT EXISTS billing_events (
         event_id TEXT PRIMARY KEY, created_at TIMESTAMPTZ NOT NULL DEFAULT now()
        )
        SQL
      schema.exec <<-SQL
        CREATE TABLE IF NOT EXISTS licensed_deployments (
         id UUID PRIMARY KEY, organization_id UUID NOT NULL REFERENCES organizations(id),
         origin TEXT NOT NULL, secret_hash TEXT NOT NULL CHECK(length(secret_hash)=64),
         disabled_at TIMESTAMPTZ, created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
         UNIQUE(organization_id,origin), UNIQUE(organization_id,id)
        )
        SQL
      schema.exec <<-SQL
        CREATE TABLE IF NOT EXISTS licensed_oauth_codes (
         code_hash TEXT PRIMARY KEY CHECK(length(code_hash)=64),
         organization_id UUID NOT NULL, deployment_id UUID NOT NULL, account_id BIGINT NOT NULL,
         browser_hash TEXT NOT NULL REFERENCES control_browser_sessions(token_hash) ON DELETE CASCADE,
         challenge TEXT NOT NULL CHECK(length(challenge)=43), expires_at TIMESTAMPTZ NOT NULL,
         FOREIGN KEY(organization_id,deployment_id) REFERENCES licensed_deployments(organization_id,id),
         FOREIGN KEY(organization_id,account_id) REFERENCES organization_memberships(organization_id,account_id)
        )
        SQL
      schema.exec <<-SQL
        CREATE TABLE IF NOT EXISTS licensed_access_tokens (
         token_hash TEXT PRIMARY KEY CHECK(length(token_hash)=64),
         organization_id UUID NOT NULL, deployment_id UUID NOT NULL, account_id BIGINT NOT NULL,
         browser_hash TEXT NOT NULL REFERENCES control_browser_sessions(token_hash) ON DELETE CASCADE,
         expires_at TIMESTAMPTZ NOT NULL, revoked_at TIMESTAMPTZ,
         FOREIGN KEY(organization_id,deployment_id) REFERENCES licensed_deployments(organization_id,id),
         FOREIGN KEY(organization_id,account_id) REFERENCES organization_memberships(organization_id,account_id)
        )
        SQL
      schema.exec <<-SQL
        CREATE INDEX IF NOT EXISTS licensed_codes_expiry ON licensed_oauth_codes(expires_at)
        SQL
      schema.exec <<-SQL
        CREATE INDEX IF NOT EXISTS licensed_access_expiry ON licensed_access_tokens(expires_at)
        SQL
    end
  end
end
