require "../../migration_helpers"

module JoobQUI::ControlPlane::Migrations
  class TenantManagementPages < CQL::Migration(20261031000007_i64)
    def up
      unless Database.column_exists?(schema, "organizations", "settings_revision")
        schema.alter :organizations do
          add_column :settings_revision, Int64, null: false, default: 1
        end
      end
      unless Database.column_exists?(schema, "environments", "settings_revision")
        schema.alter :environments do
          add_column :settings_revision, Int64, null: false, default: 1
        end
      end
      # CQL cannot express a PostgreSQL function as a UUID column default.
      schema.exec("ALTER TABLE control_tokens ADD COLUMN IF NOT EXISTS id UUID NOT NULL DEFAULT gen_random_uuid()")
      schema.alter :control_tokens do
        create_index :control_tokens_identity, [:id], unique: true
      end
      unless Database.column_exists?(schema, "control_alert_rules", "revision")
        schema.alter :control_alert_rules do
          add_column :revision, Int64, null: false, default: 1
        end
      end
      unless Database.column_exists?(schema, "control_alert_rules", "observation")
        schema.alter :control_alert_rules do
          add_column :observation, JSON::Any, null: false, default: "{}"
        end
      end
      unless Database.column_exists?(schema, "control_alert_rules", "observed_at")
        schema.alter :control_alert_rules do
          add_column :observed_at, Time, null: true
        end
        Database.postgres_types(schema, :control_alert_rules, timestamptz: [:observed_at])
      end
      schema.alter :control_alert_rules do
        create_index :control_alert_rules_scope, [:organization_id, :environment_id, :id]
      end
      # CQL indexes do not expose per-column sort direction.
      schema.exec("CREATE INDEX IF NOT EXISTS control_audit_tenant_page ON control_audit(organization_id,id DESC)")
    end

    def down
      raise CQL::Migrator::Error.new("Historical migration TenantManagementPages is irreversible; restore a database backup")
    end
  end
end
