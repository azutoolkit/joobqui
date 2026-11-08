module JoobQUI::ControlPlane::Migrations
  # Reconnecting a server rotates its credentials only once the new server has redeemed its code (the pending secret's
  # hash and the admin who asked wait in the code's row), and a deployment the platform disabled stays disabled until
  # the platform enables it again: an organization admin cannot bring it back by connecting it anew.
  class LicenceHijackHardening < CQL::Migration(20261108000003_i64)
    def up
      # Raw SQL: the table left the schema mapping (20261108000004 drops it), so `schema.alter` cannot name it.
      schema.exec("ALTER TABLE licensed_enrollment_codes ADD COLUMN secret_hash TEXT, ADD COLUMN account_id BIGINT")

      schema.alter :licensed_deployments do
        add_column :platform_disabled_at, Time, null: true, sql_type: :timestamptz
      end
    end

    def down
      schema.alter :licensed_deployments do
        drop_column :platform_disabled_at
      end

      schema.exec("ALTER TABLE licensed_enrollment_codes DROP COLUMN account_id, DROP COLUMN secret_hash")
    end
  end
end
