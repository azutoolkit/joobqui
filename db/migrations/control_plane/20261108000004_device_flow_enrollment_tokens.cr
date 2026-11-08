module JoobQUI::ControlPlane::Migrations
  # Connecting a self-hosted server by device code (a short code the server shows, approved by an org admin on the
  # portal) and by enrollment token (unattended installs) replaces the browser-redirect connect, whose one-time codes
  # table goes. A deployment can register an installation public key that must sign its check-ins; check-in nonces are
  # kept for the replay window. The portal also records concurrent-instance anomalies per deployment and an optional
  # per-organization instance limit.
  class DeviceFlowEnrollmentTokens < CQL::Migration(20261108000004_i64)
    def up
      schema.exec(<<-SQL)
        CREATE TABLE licensed_device_requests (
          device_hash TEXT PRIMARY KEY CHECK (length(device_hash) = 64),
          user_code_hash TEXT NOT NULL UNIQUE CHECK (length(user_code_hash) = 64),
          origin TEXT NOT NULL,
          name TEXT NOT NULL DEFAULT '',
          software_version TEXT NOT NULL DEFAULT '',
          client_ip TEXT,
          public_key TEXT,
          status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','approved','denied','redeemed')),
          organization_id UUID REFERENCES organizations(id) ON DELETE CASCADE,
          account_id BIGINT,
          interval_seconds INTEGER NOT NULL DEFAULT 5,
          last_polled_at TIMESTAMPTZ,
          expires_at TIMESTAMPTZ NOT NULL,
          created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
          decided_at TIMESTAMPTZ
        )
        SQL
      schema.exec("CREATE INDEX licensed_device_requests_expiry ON licensed_device_requests(expires_at)")
      schema.exec("CREATE INDEX licensed_device_requests_client ON licensed_device_requests(client_ip, created_at)")
      schema.exec(<<-SQL)
        CREATE TABLE licensed_enrollment_tokens (
          id UUID PRIMARY KEY,
          organization_id UUID NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
          token_hash TEXT NOT NULL UNIQUE CHECK (length(token_hash) = 64),
          hint TEXT NOT NULL DEFAULT '',
          name TEXT NOT NULL DEFAULT '',
          allowed_origin TEXT,
          max_uses INTEGER NOT NULL DEFAULT 1 CHECK (max_uses BETWEEN 1 AND 10),
          uses INTEGER NOT NULL DEFAULT 0 CHECK (uses >= 0),
          expires_at TIMESTAMPTZ NOT NULL,
          revoked_at TIMESTAMPTZ,
          created_by BIGINT,
          created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
          last_used_at TIMESTAMPTZ
        )
        SQL
      schema.exec("CREATE INDEX licensed_enrollment_tokens_organization ON licensed_enrollment_tokens(organization_id, created_at DESC)")
      schema.exec(<<-SQL)
        CREATE TABLE licensed_checkin_nonces (
          deployment_id UUID NOT NULL REFERENCES licensed_deployments(id) ON DELETE CASCADE,
          nonce TEXT NOT NULL CHECK (length(nonce) BETWEEN 16 AND 64),
          seen_at TIMESTAMPTZ NOT NULL DEFAULT now(),
          PRIMARY KEY (deployment_id, nonce)
        )
        SQL
      schema.exec("ALTER TABLE licensed_deployments ADD COLUMN installation_key TEXT, ADD COLUMN anomaly_flags TEXT, " \
                  "ADD COLUMN anomaly_seen_at TIMESTAMPTZ, ADD COLUMN anomaly_notified_at TIMESTAMPTZ")
      schema.exec("ALTER TABLE billing_accounts ADD COLUMN max_instances INTEGER CHECK (max_instances IS NULL OR max_instances >= 0)")
      # Raw SQL: the table is no longer in the schema mapping.
      schema.exec("DROP TABLE IF EXISTS licensed_enrollment_codes")
    end

    def down
      # The schema DSL, not raw SQL: the earlier migrations' `down` alter and drop this table through the schema, which
      # must know it (it is no longer in the mapping).
      schema.table :licensed_enrollment_codes do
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
      schema.licensed_enrollment_codes.create!
      schema.exec("ALTER TABLE billing_accounts DROP COLUMN max_instances")
      schema.exec("ALTER TABLE licensed_deployments DROP COLUMN installation_key, DROP COLUMN anomaly_flags, " \
                  "DROP COLUMN anomaly_seen_at, DROP COLUMN anomaly_notified_at")
      schema.exec("DROP TABLE licensed_checkin_nonces")
      schema.exec("DROP TABLE licensed_enrollment_tokens")
      schema.exec("DROP TABLE licensed_device_requests")
    end
  end
end
