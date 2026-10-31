require "../migration_helpers"

module JoobQUI::Migrations
  # The second factor: a sealed TOTP secret, whether it is on and the newest step accepted (so a code cannot be used
  # twice), and one row per recovery code, kept as a hash only.
  class AddMfaToAccounts < CQL::Migration(20261023014001_i64)
    def up
      unless Database.column_exists?(schema, "accounts", "mfa_secret")
        schema.alter :accounts do
          add_column :mfa_secret, String, null: true
        end
        Database.postgres_types(schema, :accounts, text: [:mfa_secret])
      end
      unless Database.column_exists?(schema, "accounts", "mfa_enabled")
        schema.alter :accounts do
          add_column :mfa_enabled, Bool, null: false, default: false
        end
      end
      unless Database.column_exists?(schema, "accounts", "mfa_last_step")
        schema.alter :accounts do
          add_column :mfa_last_step, Int64, null: true
        end
      end
      fresh = !Database.table_exists?(schema, "mfa_recovery_codes")
      schema.table :mfa_recovery_codes do
        primary :id, Int64
        bigint :account_id
        varchar :code_hash, size: 64
        timestamp :used_at, null: true
        timestamp :created_at, default: "CURRENT_TIMESTAMP"
        foreign_key :account_id, references: :accounts, on_delete: :cascade, name: "mfa_recovery_codes_account_id_fkey"
        index [:account_id, :code_hash], unique: true, name: "mfa_recovery_codes_account_hash"
      end
      schema.mfa_recovery_codes.create!
      Database.postgres_types(schema, :mfa_recovery_codes, timestamptz: [:used_at, :created_at]) if fresh
    end

    def down
      raise CQL::Migrator::Error.new("Historical migration add_mfa_to_accounts is irreversible; restore a database backup")
    end
  end
end
