module JoobQUI::ControlPlane::Migrations
  class TenantManagementPages < CQL::Migration(20261031000007_i64)
    def up
      schema.alter :organizations do
        add_column :settings_revision, Int64, null: false, default: 1
      end
      schema.alter :environments do
        add_column :settings_revision, Int64, null: false, default: 1
      end
      # CQL cannot express a PostgreSQL function as a UUID column default.
      schema.exec("ALTER TABLE control_tokens ADD COLUMN id UUID NOT NULL DEFAULT gen_random_uuid()")
      schema.alter :control_tokens do
        add_index [:id], unique: true, name: :control_tokens_identity
      end
      schema.alter :control_alert_rules do
        add_column :revision, Int64, null: false, default: 1
      end
      schema.alter :control_alert_rules do
        add_column :observation, JSON::Any, null: false, default: "{}"
      end
      schema.alter :control_alert_rules do
        add_column :observed_at, Time, null: true
      end
      schema.alter :control_alert_rules do
        change_column :observed_at, Time, sql_type: :timestamptz
      end
      schema.alter :control_alert_rules do
        add_index [:organization_id, :environment_id, :id], name: :control_alert_rules_scope
      end
      # CQL indexes do not expose per-column sort direction.
      schema.exec("CREATE INDEX control_audit_tenant_page ON control_audit(organization_id,id DESC)")
    end

    def down
      schema.alter(:control_audit) { drop_index :control_audit_tenant_page }
      schema.alter :control_alert_rules do
        drop_index :control_alert_rules_scope
        drop_column :observed_at
        drop_column :observation
        drop_column :revision
      end
      schema.alter :control_tokens do
        drop_index :control_tokens_identity
        drop_column :id
      end
      schema.alter(:environments) { drop_column :settings_revision }
      schema.alter(:organizations) { drop_column :settings_revision }
    end
  end
end
