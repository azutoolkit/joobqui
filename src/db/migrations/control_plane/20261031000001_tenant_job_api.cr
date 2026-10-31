module JoobQUI::ControlPlane::Migrations
  class TenantJobApi < CQL::Migration(20261031000001_i64)
    def up
      create_control_tokens
      schema.alter :control_sessions do
        create_index :control_sessions_account, [:account_id]
      end
    end

    private def create_control_tokens
      schema.table :control_tokens do
        primary :token_hash, String, auto_increment: false
        column :organization_id, UUID
        bigint :account_id
        column :environment_id, UUID, null: true
        timestamp :expires_at, null: true
        timestamp :revoked_at, null: true
        timestamp :created_at, default: "CURRENT_TIMESTAMP"
        foreign_key [:organization_id, :account_id], references: :organization_memberships, references_columns: [:organization_id, :account_id], name: "control_tokens_organization_id_account_id_fkey"
        foreign_key [:organization_id, :environment_id], references: :environments, references_columns: [:organization_id, :id], name: "control_tokens_organization_id_environment_id_fkey"
        check_constraint "length(token_hash) = 64", name: "control_tokens_token_hash_check"
        index [:account_id], name: "control_tokens_account"
      end
      schema.control_tokens.create!
      schema.alter :control_tokens do
        change_column :token_hash, String, sql_type: :text
        change_column :expires_at, Time, sql_type: :timestamptz
        change_column :revoked_at, Time, sql_type: :timestamptz
        change_column :created_at, Time, sql_type: :timestamptz
      end
    end

    def down
      schema.alter(:control_sessions) { drop_index :control_sessions_account }
      schema.control_tokens.drop!
    end
  end
end
