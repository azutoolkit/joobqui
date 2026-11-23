module JoobQUI::ControlPlane::Records
  # Current CQL declarations. PostgreSQL type refinements, composite primary keys
  # and expression defaults/indexes are recorded explicitly in the migrations.
  SCHEMA = CQL::Schema.define(:control_plane, adapter: CQL::Adapter::Postgres) do
    table :organizations do
      primary :id, UUID
      text :slug, unique: true, sql_type: :text
      text :name, sql_type: :text
      timestamp :created_at, default: "CURRENT_TIMESTAMP", sql_type: :timestamptz
      check_constraint "slug ~ '^[a-z0-9][a-z0-9-]{0,62}$'", name: "organizations_slug_check"
      check_constraint "length(name) BETWEEN 1 AND 200", name: "organizations_name_check"
      bigint :settings_revision, default: 1
    end

    table :accounts do
      primary :id, Int64
      varchar :email, size: 255, unique: true
      varchar :password_hash, size: 255
      varchar :username, size: 100
      boolean :active, default: true
      varchar :role, size: 20, default: "viewer"
      timestamps
      boolean :mfa_enabled, default: false
      boolean :email_verified, default: true
      boolean :platform_admin, default: false
    end

    table :organization_memberships do
      column :organization_id, UUID
      bigint :account_id
      boolean :role_locked, default: true
      text :role, sql_type: :text
      foreign_key :organization_id, references: :organizations, name: "organization_memberships_organization_id_fkey"
      foreign_key :account_id, references: :accounts, name: "organization_memberships_account_id_fkey"
      check_constraint "role IN ('viewer','operator','admin')", name: "organization_memberships_role_check"
    end

    table :environments do
      primary :id, UUID
      column :organization_id, UUID
      text :slug, sql_type: :text
      text :name, sql_type: :text
      text :sealed_credentials, sql_type: :text
      bigint :credential_revision, default: 1
      text :status, default: "pending", sql_type: :text
      json :probe_summary, default: "{}"
      timestamps sql_type: :timestamptz
      foreign_key :organization_id, references: :organizations, name: "environments_organization_id_fkey"
      unique_constraint [:organization_id, :slug], name: "environments_organization_id_slug_key"
      unique_constraint [:organization_id, :id], name: "environments_organization_id_id_key"
      check_constraint "slug ~ '^[a-z0-9][a-z0-9-]{0,62}$'", name: "environments_slug_check"
      check_constraint "length(name) BETWEEN 1 AND 200", name: "environments_name_check"
      check_constraint "credential_revision > 0", name: "environments_credential_revision_check"
      check_constraint "status IN ('pending','connected','disconnected','disabled')", name: "environments_status_check"
      bigint :settings_revision, default: 1
    end

    table :idempotency_keys do
      primary :id, UUID
      column :organization_id, UUID
      column :environment_id, UUID
      text :operation, sql_type: :text
      text :key, sql_type: :text
      text :fingerprint, sql_type: :text
      column :lease_token, UUID
      text :state, default: "processing", sql_type: :text
      timestamp :lease_until, sql_type: :timestamptz
      timestamp :expires_at, sql_type: :timestamptz
      integer :response_status, null: true
      text :response_body, null: true, sql_type: :text
      timestamp :created_at, default: "CURRENT_TIMESTAMP", sql_type: :timestamptz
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

    table :control_sessions do
      primary :token_hash, String, auto_increment: false, sql_type: :text
      bigint :account_id
      timestamp :expires_at, sql_type: :timestamptz
      timestamp :revoked_at, null: true, sql_type: :timestamptz
      foreign_key :account_id, references: :accounts, name: "control_sessions_account_id_fkey"
      check_constraint "length(token_hash) = 64", name: "control_sessions_token_hash_check"
      index [:expires_at], name: "control_sessions_expiry"
      index [:account_id], name: "control_sessions_account"
    end

    table :control_rate_limits do
      primary :bucket, String, auto_increment: false, sql_type: :text
      timestamp :starts_at, sql_type: :timestamptz
      bigint :requests
      check_constraint "requests > 0", name: "control_rate_limits_requests_check"
      index [:starts_at], name: "control_rate_limits_expiry"
    end

    table :control_audit do
      primary :id, Int64
      column :organization_id, UUID
      text :actor, sql_type: :text
      text :action, sql_type: :text
      text :outcome, sql_type: :text
      timestamp :created_at, default: "CURRENT_TIMESTAMP", sql_type: :timestamptz
      foreign_key :organization_id, references: :organizations, name: "control_audit_organization_id_fkey"
      column :environment_id, UUID, null: true
      column :job_id, UUID, null: true
      index [:organization_id, :environment_id, :created_at], name: "control_audit_environment"
    end

    table :control_tokens do
      primary :token_hash, String, auto_increment: false, sql_type: :text
      column :organization_id, UUID
      bigint :account_id
      column :environment_id, UUID, null: true
      timestamp :expires_at, null: true, sql_type: :timestamptz
      timestamp :revoked_at, null: true, sql_type: :timestamptz
      timestamp :created_at, default: "CURRENT_TIMESTAMP", sql_type: :timestamptz
      foreign_key [:organization_id, :account_id], references: :organization_memberships, references_columns: [:organization_id, :account_id], name: "control_tokens_organization_id_account_id_fkey"
      foreign_key [:organization_id, :environment_id], references: :environments, references_columns: [:organization_id, :id], name: "control_tokens_organization_id_environment_id_fkey"
      check_constraint "length(token_hash) = 64", name: "control_tokens_token_hash_check"
      index [:account_id], name: "control_tokens_account"
      column :id, UUID
      index [:id], unique: true, name: "control_tokens_identity"
    end

    table :control_browser_sessions do
      primary :token_hash, String, auto_increment: false, sql_type: :text
      text :source_token_hash, sql_type: :text
      bigint :account_id
      column :organization_id, UUID, null: true
      column :environment_id, UUID, null: true
      timestamp :expires_at, sql_type: :timestamptz
      timestamp :revoked_at, null: true, sql_type: :timestamptz
      foreign_key :account_id, references: :accounts, name: "control_browser_sessions_account_id_fkey"
      foreign_key :organization_id, references: :organizations, name: "control_browser_sessions_organization_id_fkey"
      foreign_key [:organization_id, :environment_id], references: :environments, references_columns: [:organization_id, :id], name: "control_browser_sessions_organization_id_environment_id_fkey"
      check_constraint "length(token_hash) = 64", name: "control_browser_sessions_token_hash_check"
      check_constraint "length(source_token_hash) = 64", name: "control_browser_sessions_source_token_hash_check"
      check_constraint "environment_id IS NULL OR organization_id IS NOT NULL", name: "control_browser_sessions_check"
      index [:expires_at], name: "browser_session_expiry"
    end

    table :billing_accounts do
      primary :organization_id, UUID
      text :customer_id, unique: true, sql_type: :text
      text :subscription_id, null: true, unique: true, sql_type: :text
      text :state, default: "unverified", sql_type: :text
      timestamp :paid_until, null: true, sql_type: :timestamptz
      timestamp :verified_at, null: true, sql_type: :timestamptz
      boolean :financial_hold, default: false
      foreign_key :organization_id, references: :organizations, name: "billing_accounts_organization_id_fkey"
      text :tier, default: "pro", sql_type: :text
      integer :max_users, default: 0
      integer :max_deployments, default: 1
      boolean :sso_allowed, default: false
      boolean :manual_override, default: false
      # `paid_until` is the end of a grace period (a failed renewal), not of a paid period: see the migration.
      boolean :in_arrears, default: false
      # Deployments granted beyond the tier's (`max_deployments` is the tier's plus this); see the migration.
      integer :extra_deployments, default: 0
      # Per-customer Pro key lifetime (days); NULL falls back to JOOBQUI_PRO_KEY_TTL_DAYS. Editable only by the
      # platform admin.
      integer :pro_key_ttl_days, null: true
      # When this organisation's one-time Pro trial token was issued (NULL ⇒ not yet used).
      timestamp :pro_trial_issued_at, null: true, sql_type: :timestamptz
      # When the admins were mailed that the trial ends in three days, and that it ended (`Licensing::TrialNotices`).
      timestamp :trial_until, null: true, sql_type: :timestamptz
      timestamp :pro_trial_reminded_at, null: true, sql_type: :timestamptz
      timestamp :pro_trial_ended_notified_at, null: true, sql_type: :timestamptz
      # Platform override of the tier's soft limit of instances per licence (0 = unlimited, NULL = tier default).
      integer :max_instances, null: true
    end

    table :billing_events do
      primary :event_id, String, auto_increment: false, sql_type: :text
      timestamp :created_at, default: "CURRENT_TIMESTAMP", sql_type: :timestamptz
    end

    # Invitations to join an organization (`Invitations`): the link's token as a hash, ended by acceptance,
    # revocation or time.
    table :organization_invitations do
      primary :id, UUID
      column :organization_id, UUID
      text :email, sql_type: :text
      text :role, sql_type: :text
      text :token_hash, sql_type: :text
      bigint :invited_by, null: true
      timestamp :created_at, default: "CURRENT_TIMESTAMP", sql_type: :timestamptz
      timestamp :expires_at, sql_type: :timestamptz
      timestamp :accepted_at, null: true, sql_type: :timestamptz
      timestamp :revoked_at, null: true, sql_type: :timestamptz
      foreign_key :organization_id, references: :organizations, on_delete: :cascade, name: "organization_invitations_organization_id_fkey"
      foreign_key :invited_by, references: :accounts, on_delete: :set_null, name: "organization_invitations_invited_by_fkey"
      unique_constraint [:token_hash], name: "organization_invitations_token_hash_key"
      check_constraint "role IN ('viewer','operator','admin')", name: "organization_invitations_role_check"
      check_constraint "length(email) BETWEEN 3 AND 254 AND email = lower(email)", name: "organization_invitations_email_check"
    end

    # The Terms a customer accepted (`TermsAcceptances.record`): once per organization, version and context.
    table :terms_acceptances do
      primary :id, UUID
      column :organization_id, UUID
      bigint :account_id, null: true
      text :email, null: true, sql_type: :text
      text :terms_version, sql_type: :text
      text :context, sql_type: :text
      timestamp :accepted_at, default: "CURRENT_TIMESTAMP", sql_type: :timestamptz
      foreign_key :organization_id, references: :organizations, name: "terms_acceptances_organization_id_fkey"
      foreign_key :account_id, references: :accounts, on_delete: :set_null, name: "terms_acceptances_account_id_fkey"
      unique_constraint [:organization_id, :terms_version, :context], name: "terms_acceptances_organization_id_terms_version_context_key"
      check_constraint "context IN ('signup','checkout')", name: "terms_acceptances_context_check"
      check_constraint "length(terms_version) BETWEEN 1 AND 40", name: "terms_acceptances_terms_version_check"
      check_constraint "email IS NULL OR length(email) BETWEEN 1 AND 254", name: "terms_acceptances_email_check"
    end

    table :licensed_deployments do
      primary :id, UUID
      column :organization_id, UUID
      text :origin, sql_type: :text
      text :auth_protocol, default: "legacy"
      text :secret_hash, sql_type: :text
      timestamp :disabled_at, null: true, sql_type: :timestamptz
      timestamp :created_at, default: "CURRENT_TIMESTAMP", sql_type: :timestamptz
      foreign_key :organization_id, references: :organizations, name: "licensed_deployments_organization_id_fkey"
      unique_constraint [:organization_id, :origin], name: "licensed_deployments_organization_id_origin_key"
      unique_constraint [:organization_id, :id], name: "licensed_deployments_organization_id_id_key"
      check_constraint "length(secret_hash) = 64", name: "licensed_deployments_secret_hash_check"
      text :name, default: "", sql_type: :text
      timestamp :last_heartbeat_at, null: true, sql_type: :timestamptz
      integer :reported_users, default: 0
      text :reported_version, null: true, sql_type: :text
      # When the platform admin revoked this deployment's Pro entitlement; takes effect at the next renewal (no Pro
      # token is issued). NULL ⇒ not revoked. Core keeps working.
      timestamp :pro_revoked_at, null: true, sql_type: :timestamptz
      # When the platform admin disabled it. Only the platform enables it again; the organization cannot reconnect it.
      timestamp :platform_disabled_at, null: true, sql_type: :timestamptz
      # The installation's Ed25519 public key (base64), registered when the server connected: its check-ins must be
      # signed with the matching private key. NULL for a server connected by an older version (Basic only).
      text :installation_key, null: true, sql_type: :text
      # Concurrent-instance / copy signals seen at the last check-ins (comma-separated), when, and when the admins
      # were last mailed about them (at most daily).
      text :anomaly_flags, null: true, sql_type: :text
      timestamp :anomaly_seen_at, null: true, sql_type: :timestamptz
      timestamp :anomaly_notified_at, null: true, sql_type: :timestamptz
      # Consecutive check-ins that saw more instances than the limit: the signal is raised from the second on.
      integer :limit_exceeded_checkins, default: 0
    end

    # Per-renewal Pro usage telemetry, for the platform admin's anomaly detection (advisory only, never blocking).
    table :pro_usage_reports do
      primary :id, Int64, auto_increment: true
      column :organization_id, UUID
      column :deployment_id, UUID
      text :instance_id, sql_type: :text
      integer :worker_count, default: 0
      text :features, default: "", sql_type: :text
      text :source_ip, null: true, sql_type: :text
      boolean :pro_active, default: true
      timestamp :reported_at, default: "CURRENT_TIMESTAMP", sql_type: :timestamptz
      foreign_key [:organization_id, :deployment_id], references: :licensed_deployments, references_columns: [:organization_id, :id], on_delete: :cascade, name: "pro_usage_reports_deployment_fkey"
      check_constraint "length(instance_id) BETWEEN 1 AND 128", name: "pro_usage_reports_instance_id_check"
      index [:deployment_id, :reported_at], name: "pro_usage_reports_deployment_time"
      index [:reported_at], name: "pro_usage_reports_reported_at"
    end

    # The redirect connect's one-time codes: unused since the device-code connect, kept until a later migration drops it
    # (replicas of the previous release still delete from it during a rolling deploy).
    table :licensed_enrollment_codes do
      primary :code_hash, String, auto_increment: false, sql_type: :text
      column :organization_id, UUID
      column :deployment_id, UUID
      text :challenge, sql_type: :text
      text :sealed_license, sql_type: :text
      timestamp :expires_at, sql_type: :timestamptz
      foreign_key [:organization_id, :deployment_id], references: :licensed_deployments, references_columns: [:organization_id, :id], on_delete: :cascade, name: "licensed_enrollment_codes_deployment_fkey"
      check_constraint "length(code_hash) = 64", name: "licensed_enrollment_codes_code_hash_check"
      check_constraint "length(challenge) = 43", name: "licensed_enrollment_codes_challenge_check"
      index [:expires_at], name: "licensed_enrollment_codes_expiry"
      text :secret_hash, null: true, sql_type: :text
      bigint :account_id, null: true
    end

    table :licensed_oauth_codes do
      primary :code_hash, String, auto_increment: false, sql_type: :text
      column :organization_id, UUID
      column :deployment_id, UUID
      bigint :account_id
      text :browser_hash, sql_type: :text
      text :challenge, sql_type: :text
      timestamp :expires_at, sql_type: :timestamptz
      foreign_key :browser_hash, references: :control_browser_sessions, references_columns: :token_hash, on_delete: :cascade, name: "licensed_oauth_codes_browser_hash_fkey"
      foreign_key [:organization_id, :deployment_id], references: :licensed_deployments, references_columns: [:organization_id, :id], name: "licensed_oauth_codes_organization_id_deployment_id_fkey"
      foreign_key [:organization_id, :account_id], references: :organization_memberships, references_columns: [:organization_id, :account_id], on_delete: :cascade, name: "licensed_oauth_codes_organization_id_account_id_fkey"
      check_constraint "length(code_hash) = 64", name: "licensed_oauth_codes_code_hash_check"
      check_constraint "length(challenge) = 43", name: "licensed_oauth_codes_challenge_check"
      index [:expires_at], name: "licensed_codes_expiry"
    end

    table :licensed_access_tokens do
      primary :token_hash, String, auto_increment: false, sql_type: :text
      column :organization_id, UUID
      column :deployment_id, UUID
      bigint :account_id
      text :browser_hash, sql_type: :text
      timestamp :expires_at, sql_type: :timestamptz
      timestamp :revoked_at, null: true, sql_type: :timestamptz
      foreign_key :browser_hash, references: :control_browser_sessions, references_columns: :token_hash, on_delete: :cascade, name: "licensed_access_tokens_browser_hash_fkey"
      foreign_key [:organization_id, :deployment_id], references: :licensed_deployments, references_columns: [:organization_id, :id], name: "licensed_access_tokens_organization_id_deployment_id_fkey"
      foreign_key [:organization_id, :account_id], references: :organization_memberships, references_columns: [:organization_id, :account_id], on_delete: :cascade, name: "licensed_access_tokens_organization_id_account_id_fkey"
      check_constraint "length(token_hash) = 64", name: "licensed_access_tokens_token_hash_check"
      index [:expires_at], name: "licensed_access_expiry"
    end
  end
end

JoobQUI::Identity.tables(JoobQUI::ControlPlane::Records::SCHEMA)
JoobQUI::Identity.factor_tables(JoobQUI::ControlPlane::Records::SCHEMA)
