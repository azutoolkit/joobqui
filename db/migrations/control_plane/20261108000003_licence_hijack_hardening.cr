module JoobQUI::ControlPlane::Migrations
  # Reconnecting a server rotates its credentials only once the new server has redeemed its code (the pending secret's
  # hash and the admin who asked wait in the code's row), and a deployment the platform disabled stays disabled until
  # the platform enables it again: an organization admin cannot bring it back by connecting it anew.
  class LicenceHijackHardening < CQL::Migration(20261108000003_i64)
    def up
      schema.alter :licensed_enrollment_codes do
        add_column :secret_hash, String, null: true, sql_type: :text
        add_column :account_id, Int64, null: true
      end

      schema.alter :licensed_deployments do
        add_column :platform_disabled_at, Time, null: true, sql_type: :timestamptz
      end
    end

    def down
      schema.alter :licensed_deployments do
        drop_column :platform_disabled_at
      end

      schema.alter :licensed_enrollment_codes do
        drop_column :account_id
        drop_column :secret_hash
      end
    end
  end
end
