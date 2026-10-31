module JoobQUI::ControlPlane::Migrations
  class TenantManagementPages < CQL::Migration(20261031000007)
    include JoobQUI::DatabaseMigrations::ForwardOnly

    def up
      schema.exec <<-SQL
        ALTER TABLE organizations ADD COLUMN IF NOT EXISTS settings_revision BIGINT NOT NULL DEFAULT 1
        SQL
      schema.exec <<-SQL
        ALTER TABLE environments ADD COLUMN IF NOT EXISTS settings_revision BIGINT NOT NULL DEFAULT 1
        SQL
      schema.exec <<-SQL
        ALTER TABLE control_tokens ADD COLUMN IF NOT EXISTS id UUID NOT NULL DEFAULT gen_random_uuid()
        SQL
      schema.exec <<-SQL
        CREATE UNIQUE INDEX IF NOT EXISTS control_tokens_identity ON control_tokens(id)
        SQL
      schema.exec <<-SQL
        ALTER TABLE control_alert_rules ADD COLUMN IF NOT EXISTS revision BIGINT NOT NULL DEFAULT 1
        SQL
      schema.exec <<-SQL
        ALTER TABLE control_alert_rules ADD COLUMN IF NOT EXISTS observation JSONB NOT NULL DEFAULT '{}'
        SQL
      schema.exec <<-SQL
        ALTER TABLE control_alert_rules ADD COLUMN IF NOT EXISTS observed_at TIMESTAMPTZ
        SQL
      schema.exec <<-SQL
        CREATE INDEX IF NOT EXISTS control_alert_rules_scope ON control_alert_rules(organization_id,environment_id,id)
        SQL
      schema.exec <<-SQL
        CREATE INDEX IF NOT EXISTS control_audit_tenant_page ON control_audit(organization_id,id DESC)
        SQL
    end
  end
end
