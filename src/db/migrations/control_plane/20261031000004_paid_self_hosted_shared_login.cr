require "../../migration_helpers"

module JoobQUI::ControlPlane::Migrations
  class PaidSelfHostedSharedLogin < CQL::Migration(20261031000004_i64)
    def up
      create_billing_accounts
      create_billing_events
      create_licensed_deployments
      create_licensed_oauth_codes
      create_licensed_access_tokens
    end

    private def create_billing_accounts
      fresh = !Database.table_exists?(schema, "billing_accounts")
      schema.table :billing_accounts do
        primary :organization_id, UUID, auto_increment: false
        text :customer_id, unique: true
        text :subscription_id, null: true, unique: true
        text :state, default: "unverified"
        timestamp :paid_until, null: true
        timestamp :verified_at, null: true
        boolean :financial_hold, default: false
        foreign_key :organization_id, references: :organizations, name: "billing_accounts_organization_id_fkey"
      end
      schema.billing_accounts.create!
      if fresh
        Database.postgres_types(schema, :billing_accounts, text: [:customer_id, :subscription_id, :state], timestamptz: [:paid_until, :verified_at])
      end
    end

    private def create_billing_events
      fresh = !Database.table_exists?(schema, "billing_events")
      schema.table :billing_events do
        primary :event_id, String, auto_increment: false
        timestamp :created_at, default: "CURRENT_TIMESTAMP"
      end
      schema.billing_events.create!
      if fresh
        Database.postgres_types(schema, :billing_events, text: [:event_id], timestamptz: [:created_at])
      end
    end

    private def create_licensed_deployments
      fresh = !Database.table_exists?(schema, "licensed_deployments")
      schema.table :licensed_deployments do
        primary :id, UUID, auto_increment: false
        column :organization_id, UUID
        text :origin
        text :secret_hash
        timestamp :disabled_at, null: true
        timestamp :created_at, default: "CURRENT_TIMESTAMP"
        foreign_key :organization_id, references: :organizations, name: "licensed_deployments_organization_id_fkey"
        unique_constraint [:organization_id, :origin], name: "licensed_deployments_organization_id_origin_key"
        unique_constraint [:organization_id, :id], name: "licensed_deployments_organization_id_id_key"
        check_constraint "length(secret_hash) = 64", name: "licensed_deployments_secret_hash_check"
      end
      schema.licensed_deployments.create!
      if fresh
        Database.postgres_types(schema, :licensed_deployments, text: [:origin, :secret_hash], timestamptz: [:disabled_at, :created_at])
      end
    end

    private def create_licensed_oauth_codes
      fresh = !Database.table_exists?(schema, "licensed_oauth_codes")
      schema.table :licensed_oauth_codes do
        primary :code_hash, String, auto_increment: false
        column :organization_id, UUID
        column :deployment_id, UUID
        bigint :account_id
        text :browser_hash
        text :challenge
        timestamp :expires_at
        foreign_key :browser_hash, references: :control_browser_sessions, references_columns: :token_hash, on_delete: :cascade, name: "licensed_oauth_codes_browser_hash_fkey"
        foreign_key [:organization_id, :deployment_id], references: :licensed_deployments, references_columns: [:organization_id, :id], name: "licensed_oauth_codes_organization_id_deployment_id_fkey"
        foreign_key [:organization_id, :account_id], references: :organization_memberships, references_columns: [:organization_id, :account_id], name: "licensed_oauth_codes_organization_id_account_id_fkey"
        check_constraint "length(code_hash) = 64", name: "licensed_oauth_codes_code_hash_check"
        check_constraint "length(challenge) = 43", name: "licensed_oauth_codes_challenge_check"
        index [:expires_at], name: "licensed_codes_expiry"
      end
      schema.licensed_oauth_codes.create!
      if fresh
        Database.postgres_types(schema, :licensed_oauth_codes, text: [:code_hash, :browser_hash, :challenge], timestamptz: [:expires_at])
      end
    end

    private def create_licensed_access_tokens
      fresh = !Database.table_exists?(schema, "licensed_access_tokens")
      schema.table :licensed_access_tokens do
        primary :token_hash, String, auto_increment: false
        column :organization_id, UUID
        column :deployment_id, UUID
        bigint :account_id
        text :browser_hash
        timestamp :expires_at
        timestamp :revoked_at, null: true
        foreign_key :browser_hash, references: :control_browser_sessions, references_columns: :token_hash, on_delete: :cascade, name: "licensed_access_tokens_browser_hash_fkey"
        foreign_key [:organization_id, :deployment_id], references: :licensed_deployments, references_columns: [:organization_id, :id], name: "licensed_access_tokens_organization_id_deployment_id_fkey"
        foreign_key [:organization_id, :account_id], references: :organization_memberships, references_columns: [:organization_id, :account_id], name: "licensed_access_tokens_organization_id_account_id_fkey"
        check_constraint "length(token_hash) = 64", name: "licensed_access_tokens_token_hash_check"
        index [:expires_at], name: "licensed_access_expiry"
      end
      schema.licensed_access_tokens.create!
      if fresh
        Database.postgres_types(schema, :licensed_access_tokens, text: [:token_hash, :browser_hash], timestamptz: [:expires_at, :revoked_at])
      end
    end

    def down
      raise CQL::Migrator::Error.new("Historical migration PaidSelfHostedSharedLogin is irreversible; restore a database backup")
    end
  end
end
