module JoobQUI::ControlPlane::Migrations
  class JobAuditContext < CQL::Migration(20261031000002)
    include JoobQUI::DatabaseMigrations::ForwardOnly

    def up
      schema.exec <<-SQL
        ALTER TABLE control_audit ADD COLUMN IF NOT EXISTS environment_id UUID
        SQL
      schema.exec <<-SQL
        ALTER TABLE control_audit ADD COLUMN IF NOT EXISTS job_id UUID
        SQL
      schema.exec <<-SQL
        CREATE INDEX IF NOT EXISTS control_audit_environment ON control_audit(organization_id,environment_id,created_at)
        SQL
    end
  end
end
