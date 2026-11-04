module JoobQUI::ControlPlane::Migrations
  class LicenseTiersAndPlatformAdmin < CQL::Migration(20261104000001_i64)
    def up
      schema.alter :accounts do
        add_column :platform_admin, Bool, null: false, default: false
      end

      schema.alter :billing_accounts do
        add_column :tier, String, null: false, default: "starter"
        add_column :max_users, Int32, null: false, default: 5
        add_column :max_deployments, Int32, null: false, default: 1
        add_column :sso_allowed, Bool, null: false, default: false
        add_column :manual_override, Bool, null: false, default: false
      end

      schema.alter :licensed_deployments do
        add_column :name, String, null: false, default: ""
        add_column :last_heartbeat_at, Time, null: true, sql_type: :timestamptz
        add_column :reported_users, Int32, null: false, default: 0
        add_column :reported_version, String, null: true
      end
    end

    def down
      schema.alter :licensed_deployments do
        drop_column :reported_version
        drop_column :reported_users
        drop_column :last_heartbeat_at
        drop_column :name
      end

      schema.alter :billing_accounts do
        drop_column :manual_override
        drop_column :sso_allowed
        drop_column :max_deployments
        drop_column :max_users
        drop_column :tier
      end

      schema.alter :accounts do
        drop_column :platform_admin
      end
    end
  end
end
