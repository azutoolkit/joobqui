module JoobQUI::ControlPlane::Migrations
  class ScopedBrowserSessions < CQL::Migration(20261031000003_i64)
    def up
      create_control_browser_sessions
    end

    private def create_control_browser_sessions
      schema.table :control_browser_sessions do
        primary :token_hash, String, auto_increment: false
        text :source_token_hash
        bigint :account_id
        column :organization_id, UUID, null: true
        column :environment_id, UUID, null: true
        timestamp :expires_at
        timestamp :revoked_at, null: true
        foreign_key :account_id, references: :accounts, name: "control_browser_sessions_account_id_fkey"
        foreign_key :organization_id, references: :organizations, name: "control_browser_sessions_organization_id_fkey"
        foreign_key [:organization_id, :environment_id], references: :environments, references_columns: [:organization_id, :id], name: "control_browser_sessions_organization_id_environment_id_fkey"
        check_constraint "length(token_hash) = 64", name: "control_browser_sessions_token_hash_check"
        check_constraint "length(source_token_hash) = 64", name: "control_browser_sessions_source_token_hash_check"
        check_constraint "environment_id IS NULL OR organization_id IS NOT NULL", name: "control_browser_sessions_check"
        index [:expires_at], name: "browser_session_expiry"
      end
      schema.control_browser_sessions.create!
      schema.alter :control_browser_sessions do
        change_column :token_hash, String, sql_type: :text
        change_column :source_token_hash, String, sql_type: :text
        change_column :expires_at, Time, sql_type: :timestamptz
        change_column :revoked_at, Time, sql_type: :timestamptz
      end
    end

    def down
      schema.control_browser_sessions.drop!
    end
  end
end
