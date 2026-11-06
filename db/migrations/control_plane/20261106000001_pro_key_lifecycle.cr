module JoobQUI::ControlPlane::Migrations
  # Per-customer Pro key lifetime, the one-time trial marker, per-deployment Pro revocation, and the usage-report
  # table the platform admin's anomaly detection reads.
  class ProKeyLifecycle < CQL::Migration(20261106000001_i64)
    def up
      schema.alter :billing_accounts do
        add_column :pro_key_ttl_days, Int32, null: true
        add_column :pro_trial_issued_at, Time, null: true, sql_type: :timestamptz
      end

      schema.alter :licensed_deployments do
        add_column :pro_revoked_at, Time, null: true, sql_type: :timestamptz
      end

      schema.table :pro_usage_reports do
        primary :id, Int64, auto_increment: true
        column :organization_id, UUID
        column :deployment_id, UUID
        text :instance_id, sql_type: :text
        integer :worker_count, default: 0
        text :features, default: "", sql_type: :text
        text :source_ip, null: true, sql_type: :text
        boolean :pro_active, default: true
        timestamp :reported_at, default: "CURRENT_TIMESTAMP", sql_type: :timestamptz
        foreign_key [:organization_id, :deployment_id], references: :licensed_deployments, references_columns: [:organization_id, :id], on_delete: :cascade, name: "pro_usage_reports_deployment_fkey"
        check_constraint "length(instance_id) BETWEEN 1 AND 128", name: "pro_usage_reports_instance_id_check"
        index [:deployment_id, :reported_at], name: "pro_usage_reports_deployment_time"
      end
      schema.pro_usage_reports.create!
    end

    def down
      schema.pro_usage_reports.drop!

      schema.alter :licensed_deployments do
        drop_column :pro_revoked_at
      end

      schema.alter :billing_accounts do
        drop_column :pro_trial_issued_at
        drop_column :pro_key_ttl_days
      end
    end
  end
end
