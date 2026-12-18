module JoobQUI::ControlPlane::Migrations
  class JobAuditContext < CQL::Migration(20261031000002_i64)
    def up
      schema.alter :control_audit do
        add_column :environment_id, UUID, null: true
      end
      schema.alter :control_audit do
        add_column :job_id, UUID, null: true
      end
      schema.alter :control_audit do
        add_index [:organization_id, :environment_id, :created_at], name: :control_audit_environment
      end
    end

    def down
      schema.alter :control_audit do
        drop_index :control_audit_environment
        drop_column :job_id
        drop_column :environment_id
      end
    end
  end
end
