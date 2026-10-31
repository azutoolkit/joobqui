module JoobQUI::ControlPlane::Migrations
  class ControlPlaneV1 < CQL::Migration(20261030000001)
    include JoobQUI::DatabaseMigrations::ForwardOnly

    def up
      schema.exec <<-SQL
        CREATE TABLE IF NOT EXISTS organizations (
          id UUID PRIMARY KEY, slug TEXT NOT NULL UNIQUE CHECK (slug ~ '^[a-z0-9][a-z0-9-]{0,62}$'),
          name TEXT NOT NULL CHECK (length(name) BETWEEN 1 AND 200), created_at TIMESTAMPTZ NOT NULL DEFAULT now()
        )
        SQL
      schema.exec <<-SQL
        -- Compatible with the existing account identity: no password data is copied.
        CREATE TABLE IF NOT EXISTS accounts (
          id BIGSERIAL PRIMARY KEY, email VARCHAR(255) NOT NULL UNIQUE,
          password_hash VARCHAR(255) NOT NULL, username VARCHAR(100) NOT NULL,
          active BOOLEAN NOT NULL DEFAULT true, role VARCHAR(20) NOT NULL DEFAULT 'viewer',
          created_at TIMESTAMP NOT NULL DEFAULT now(), updated_at TIMESTAMP NOT NULL DEFAULT now()
        )
        SQL
      schema.exec <<-SQL
        CREATE TABLE IF NOT EXISTS organization_memberships (
          organization_id UUID NOT NULL REFERENCES organizations(id), account_id BIGINT NOT NULL REFERENCES accounts(id),
          role TEXT NOT NULL CHECK (role IN ('viewer','operator','admin')), PRIMARY KEY (organization_id, account_id)
        )
        SQL
      schema.exec <<-SQL
        CREATE TABLE IF NOT EXISTS environments (
          id UUID PRIMARY KEY, organization_id UUID NOT NULL REFERENCES organizations(id),
          slug TEXT NOT NULL CHECK (slug ~ '^[a-z0-9][a-z0-9-]{0,62}$'), name TEXT NOT NULL CHECK (length(name) BETWEEN 1 AND 200),
          sealed_credentials TEXT NOT NULL, credential_revision BIGINT NOT NULL DEFAULT 1 CHECK (credential_revision > 0),
          status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','connected','disconnected','disabled')),
          probe_summary JSONB NOT NULL DEFAULT '{}', created_at TIMESTAMPTZ NOT NULL DEFAULT now(), updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
          UNIQUE (organization_id, slug), UNIQUE (organization_id, id)
        )
        SQL
      schema.exec <<-SQL
        CREATE TABLE IF NOT EXISTS idempotency_keys (
          id UUID PRIMARY KEY, organization_id UUID NOT NULL, environment_id UUID NOT NULL,
          operation TEXT NOT NULL CHECK (length(operation) BETWEEN 1 AND 100), key TEXT NOT NULL CHECK (length(key) BETWEEN 1 AND 200),
          fingerprint TEXT NOT NULL CHECK (length(fingerprint) = 64), lease_token UUID NOT NULL,
          state TEXT NOT NULL DEFAULT 'processing' CHECK (state IN ('processing','completed')),
          lease_until TIMESTAMPTZ NOT NULL DEFAULT now() + interval '30 seconds',
          expires_at TIMESTAMPTZ NOT NULL DEFAULT now() + interval '24 hours',
          response_status INTEGER CHECK (response_status BETWEEN 100 AND 599), response_body TEXT,
          created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
          FOREIGN KEY (organization_id, environment_id) REFERENCES environments(organization_id, id),
          UNIQUE (organization_id, environment_id, operation, key),
          CHECK ((state = 'completed') = (response_status IS NOT NULL AND response_body IS NOT NULL))
        )
        SQL
      schema.exec <<-SQL
        CREATE INDEX IF NOT EXISTS idempotency_expiry ON idempotency_keys(expires_at)
        SQL
      schema.exec <<-SQL
        CREATE TABLE IF NOT EXISTS control_sessions (
          token_hash TEXT PRIMARY KEY CHECK (length(token_hash) = 64), account_id BIGINT NOT NULL REFERENCES accounts(id),
          expires_at TIMESTAMPTZ NOT NULL, revoked_at TIMESTAMPTZ
        )
        SQL
      schema.exec <<-SQL
        CREATE INDEX IF NOT EXISTS control_sessions_expiry ON control_sessions(expires_at)
        SQL
      schema.exec <<-SQL
        CREATE TABLE IF NOT EXISTS control_rate_limits (
          bucket TEXT PRIMARY KEY, starts_at TIMESTAMPTZ NOT NULL, requests BIGINT NOT NULL CHECK (requests > 0)
        )
        SQL
      schema.exec <<-SQL
        CREATE INDEX IF NOT EXISTS control_rate_limits_expiry ON control_rate_limits(starts_at)
        SQL
      schema.exec <<-SQL
        CREATE TABLE IF NOT EXISTS control_audit (
          id BIGSERIAL PRIMARY KEY, organization_id UUID NOT NULL REFERENCES organizations(id), actor TEXT NOT NULL,
          action TEXT NOT NULL, outcome TEXT NOT NULL, created_at TIMESTAMPTZ NOT NULL DEFAULT now()
        )
        SQL
      schema.exec <<-SQL
        CREATE TABLE IF NOT EXISTS control_alert_rules (
          id UUID PRIMARY KEY, organization_id UUID NOT NULL, environment_id UUID NOT NULL, definition JSONB NOT NULL,
          FOREIGN KEY (organization_id, environment_id) REFERENCES environments(organization_id, id)
        )
        SQL
    end
  end
end
