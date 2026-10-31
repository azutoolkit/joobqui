require "../../migration_helpers"

module JoobQUI::ControlPlane::Migrations
  class JobAuditContext < CQL::Migration(20261031000002_i64)
    def up
      unless Database.column_exists?(schema, "control_audit", "environment_id")
        schema.alter :control_audit do
          add_column :environment_id, UUID, null: true
        end
      end
      unless Database.column_exists?(schema, "control_audit", "job_id")
        schema.alter :control_audit do
          add_column :job_id, UUID, null: true
        end
      end
      schema.alter :control_audit do
        create_index :control_audit_environment, [:organization_id, :environment_id, :created_at]
      end
    end

    def down
      raise CQL::Migrator::Error.new("Historical migration JobAuditContext is irreversible; restore a database backup")
    end
  end
end
