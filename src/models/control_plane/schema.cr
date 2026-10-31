require "./persistence"

module JoobQUI::ControlPlane::Records
  # Mapping metadata only. SQL migrations remain the authority for constraints and defaults.
  SCHEMA = CQL::Schema.define(:control_plane, uri: "postgres://localhost/joobqui",
    adapter: CQL::Adapter::Postgres, source: UnboundSource.new) do
    table :billing_accounts do
      primary :organization_id, UUID, auto_increment: false
      column :customer_id, String
      column :subscription_id, String, null: true
      column :state, String
      column :paid_until, Time, null: true
      column :verified_at, Time, null: true
      column :financial_hold, Bool
    end
    table :billing_events do
      primary :event_id, String, auto_increment: false
      column :created_at, Time
    end
    table :control_alert_rules do
      primary :id, UUID, auto_increment: false
      column :organization_id, UUID
      column :environment_id, UUID
      column :definition, JSON::Any
      column :revision, Int64
      column :observation, JSON::Any
      column :observed_at, Time, null: true
    end
    table :control_audit do
      primary :id, Int64, auto_increment: true
      column :organization_id, UUID
      column :actor, String
      column :action, String
      column :outcome, String
      column :created_at, Time
      column :environment_id, UUID, null: true
      column :job_id, UUID, null: true
    end
    table :control_browser_sessions do
      primary :token_hash, String, auto_increment: false
      column :source_token_hash, String
      column :account_id, Int64
      column :organization_id, UUID, null: true
      column :environment_id, UUID, null: true
      column :expires_at, Time
      column :revoked_at, Time, null: true
    end
    table :control_rate_limits do
      primary :bucket, String, auto_increment: false
      column :starts_at, Time
      column :requests, Int64
    end
    table :control_sessions do
      primary :token_hash, String, auto_increment: false
      column :account_id, Int64
      column :expires_at, Time
      column :revoked_at, Time, null: true
    end
    table :control_tokens do
      primary :token_hash, String, auto_increment: false
      column :id, UUID
      column :organization_id, UUID
      column :account_id, Int64
      column :environment_id, UUID, null: true
      column :expires_at, Time, null: true
      column :revoked_at, Time, null: true
      column :created_at, Time
    end
    table :environments do
      primary :id, UUID, auto_increment: false
      column :organization_id, UUID
      column :slug, String
      column :name, String
      column :sealed_credentials, String
      column :credential_revision, Int64
      column :status, String
      column :probe_summary, JSON::Any
      column :created_at, Time
      column :updated_at, Time
      column :settings_revision, Int64
    end
    table :idempotency_keys do
      primary :id, UUID, auto_increment: false
      column :organization_id, UUID
      column :environment_id, UUID
      column :operation, String
      column :key, String
      column :fingerprint, String
      column :lease_token, UUID
      column :state, String
      column :lease_until, Time
      column :expires_at, Time
      column :response_status, Int32, null: true
      column :response_body, String, null: true
      column :created_at, Time
    end
    table :licensed_access_tokens do
      primary :token_hash, String, auto_increment: false
      column :organization_id, UUID
      column :deployment_id, UUID
      column :account_id, Int64
      column :browser_hash, String
      column :expires_at, Time
      column :revoked_at, Time, null: true
    end
    table :licensed_deployments do
      primary :id, UUID, auto_increment: false
      column :organization_id, UUID
      column :origin, String
      column :secret_hash, String
      column :disabled_at, Time, null: true
      column :created_at, Time
    end
    table :licensed_oauth_codes do
      primary :code_hash, String, auto_increment: false
      column :organization_id, UUID
      column :deployment_id, UUID
      column :account_id, Int64
      column :browser_hash, String
      column :challenge, String
      column :expires_at, Time
    end
    table :organization_memberships do
      column :organization_id, UUID
      column :account_id, Int64
      column :role, String
    end
    table :organizations do
      primary :id, UUID, auto_increment: false
      column :slug, String
      column :name, String
      column :created_at, Time
      column :settings_revision, Int64
    end
  end
end
