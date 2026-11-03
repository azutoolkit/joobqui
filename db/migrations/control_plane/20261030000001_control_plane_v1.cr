module JoobQUI::ControlPlane::Migrations
  class ControlPlaneV1 < CQL::Migration(20261030000001_i64)
    def up
      create_organizations
      create_accounts
      create_organization_memberships
      create_environments
      create_idempotency_keys
      create_control_sessions
      create_control_rate_limits
      create_control_audit
      create_control_alert_rules
    end

    private def create_organizations
      schema.table :organizations do
        primary :id, UUID, auto_increment: false
        text :slug, unique: true
        text :name
        timestamp :created_at, default: "CURRENT_TIMESTAMP"
        check_constraint "slug ~ '^[a-z0-9][a-z0-9-]{0,62}$'", name: "organizations_slug_check"
        check_constraint "length(name) BETWEEN 1 AND 200", name: "organizations_name_check"
      end
      schema.organizations.create!
      schema.alter :organizations do
        change_column :slug, String, sql_type: :text
        change_column :name, String, sql_type: :text
        change_column :created_at, Time, sql_type: :timestamptz
      end
    end

    private def create_accounts
      schema.table :accounts do
        primary :id, Int64
        varchar :email, size: 255, unique: true
        varchar :password_hash, size: 255
        varchar :username, size: 100
        boolean :active, default: true
        varchar :role, size: 20, default: "viewer"
        timestamps
      end
      schema.accounts.create!
    end

    private def create_organization_memberships
      schema.table :organization_memberships do
        column :organization_id, UUID
        bigint :account_id
        text :role
        foreign_key :organization_id, references: :organizations, name: "organization_memberships_organization_id_fkey"
        foreign_key :account_id, references: :accounts, name: "organization_memberships_account_id_fkey"
        check_constraint "role IN ('viewer','operator','admin')", name: "organization_memberships_role_check"
      end
      schema.organization_memberships.create!
      schema.alter :organization_memberships do
        change_column :role, String, sql_type: :text
      end
      schema.exec("ALTER TABLE organization_memberships ADD PRIMARY KEY (organization_id, account_id)")
    end

    private def create_environments
      schema.table :environments do
        primary :id, UUID, auto_increment: false
        column :organization_id, UUID
        text :slug
        text :name
        text :sealed_credentials
        bigint :credential_revision, default: 1
        text :status, default: "pending"
        json :probe_summary, default: "{}"
        timestamps
        foreign_key :organization_id, references: :organizations, name: "environments_organization_id_fkey"
        unique_constraint [:organization_id, :slug], name: "environments_organization_id_slug_key"
        unique_constraint [:organization_id, :id], name: "environments_organization_id_id_key"
        check_constraint "slug ~ '^[a-z0-9][a-z0-9-]{0,62}$'", name: "environments_slug_check"
        check_constraint "length(name) BETWEEN 1 AND 200", name: "environments_name_check"
        check_constraint "credential_revision > 0", name: "environments_credential_revision_check"
        check_constraint "status IN ('pending','connected','disconnected','disabled')", name: "environments_status_check"
      end
      schema.environments.create!
      schema.alter :environments do
        change_column :slug, String, sql_type: :text
        change_column :name, String, sql_type: :text
        change_column :sealed_credentials, String, sql_type: :text
        change_column :status, String, sql_type: :text
        change_column :created_at, Time, sql_type: :timestamptz
        change_column :updated_at, Time, sql_type: :timestamptz
      end
    end

    private def create_idempotency_keys
      schema.table :idempotency_keys do
        primary :id, UUID, auto_increment: false
        column :organization_id, UUID
        column :environment_id, UUID
        text :operation
        text :key
        text :fingerprint
        column :lease_token, UUID
        text :state, default: "processing"
        timestamp :lease_until
        timestamp :expires_at
        integer :response_status, null: true
        text :response_body, null: true
        timestamp :created_at, default: "CURRENT_TIMESTAMP"
        foreign_key [:organization_id, :environment_id], references: :environments, references_columns: [:organization_id, :id], name: "idempotency_keys_organization_id_environment_id_fkey"
        unique_constraint [:organization_id, :environment_id, :operation, :key], name: "idempotency_keys_organization_id_environment_id_operation_k_key"
        check_constraint "length(operation) BETWEEN 1 AND 100", name: "idempotency_keys_operation_check"
        check_constraint "length(key) BETWEEN 1 AND 200", name: "idempotency_keys_key_check"
        check_constraint "length(fingerprint) = 64", name: "idempotency_keys_fingerprint_check"
        check_constraint "state IN ('processing','completed')", name: "idempotency_keys_state_check"
        check_constraint "response_status BETWEEN 100 AND 599", name: "idempotency_keys_response_status_check"
        check_constraint "(state = 'completed') = (response_status IS NOT NULL AND response_body IS NOT NULL)", name: "idempotency_keys_check"
        index [:expires_at], name: "idempotency_expiry"
      end
      schema.idempotency_keys.create!
      schema.alter :idempotency_keys do
        change_column :operation, String, sql_type: :text
        change_column :key, String, sql_type: :text
        change_column :fingerprint, String, sql_type: :text
        change_column :state, String, sql_type: :text
        change_column :response_body, String, sql_type: :text
        change_column :lease_until, Time, sql_type: :timestamptz
        change_column :expires_at, Time, sql_type: :timestamptz
        change_column :created_at, Time, sql_type: :timestamptz
      end
      schema.exec("ALTER TABLE idempotency_keys ALTER COLUMN lease_until SET DEFAULT now() + interval '30 seconds', ALTER COLUMN expires_at SET DEFAULT now() + interval '24 hours'")
    end

    private def create_control_sessions
      schema.table :control_sessions do
        primary :token_hash, String, auto_increment: false
        bigint :account_id
        timestamp :expires_at
        timestamp :revoked_at, null: true
        foreign_key :account_id, references: :accounts, name: "control_sessions_account_id_fkey"
        check_constraint "length(token_hash) = 64", name: "control_sessions_token_hash_check"
        index [:expires_at], name: "control_sessions_expiry"
      end
      schema.control_sessions.create!
      schema.alter :control_sessions do
        change_column :token_hash, String, sql_type: :text
        change_column :expires_at, Time, sql_type: :timestamptz
        change_column :revoked_at, Time, sql_type: :timestamptz
      end
    end

    private def create_control_rate_limits
      schema.table :control_rate_limits do
        primary :bucket, String, auto_increment: false
        timestamp :starts_at
        bigint :requests
        check_constraint "requests > 0", name: "control_rate_limits_requests_check"
        index [:starts_at], name: "control_rate_limits_expiry"
      end
      schema.control_rate_limits.create!
      schema.alter :control_rate_limits do
        change_column :bucket, String, sql_type: :text
        change_column :starts_at, Time, sql_type: :timestamptz
      end
    end

    private def create_control_audit
      schema.table :control_audit do
        primary :id, Int64
        column :organization_id, UUID
        text :actor
        text :action
        text :outcome
        timestamp :created_at, default: "CURRENT_TIMESTAMP"
        foreign_key :organization_id, references: :organizations, name: "control_audit_organization_id_fkey"
      end
      schema.control_audit.create!
      schema.alter :control_audit do
        change_column :actor, String, sql_type: :text
        change_column :action, String, sql_type: :text
        change_column :outcome, String, sql_type: :text
        change_column :created_at, Time, sql_type: :timestamptz
      end
    end

    private def create_control_alert_rules
      schema.table :control_alert_rules do
        primary :id, UUID, auto_increment: false
        column :organization_id, UUID
        column :environment_id, UUID
        json :definition
        foreign_key [:organization_id, :environment_id], references: :environments, references_columns: [:organization_id, :id], name: "control_alert_rules_organization_id_environment_id_fkey"
      end
      schema.control_alert_rules.create!
    end

    def down
      schema.control_alert_rules.drop!
      schema.control_audit.drop!
      schema.control_rate_limits.drop!
      schema.control_sessions.drop!
      schema.idempotency_keys.drop!
      schema.environments.drop!
      schema.organization_memberships.drop!
      schema.accounts.drop!
      schema.organizations.drop!
    end
  end
end
