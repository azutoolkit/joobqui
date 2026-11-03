module JoobQUI::Migrations
  # The second factor: a sealed TOTP secret, whether it is on and the newest step accepted (so a code cannot be used
  # twice), and one row per recovery code, kept as a hash only.
  class AddMfaToAccounts < CQL::Migration(20261023014001_i64)
    def up
      schema.alter :accounts do
        add_column :mfa_secret, String, null: true
      end
      schema.alter :accounts do
        change_column :mfa_secret, String, sql_type: :text
      end
      schema.alter :accounts do
        add_column :mfa_enabled, Bool, null: false, default: false
      end
      schema.alter :accounts do
        add_column :mfa_last_step, Int64, null: true
      end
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
      schema.alter :mfa_recovery_codes do
        change_column :used_at, Time, sql_type: :timestamptz
        change_column :created_at, Time, sql_type: :timestamptz
      end
    end

    def down
      schema.mfa_recovery_codes.drop!
      schema.alter :accounts do
        drop_column :mfa_last_step
        drop_column :mfa_enabled
        drop_column :mfa_secret
      end
    end
  end
end
