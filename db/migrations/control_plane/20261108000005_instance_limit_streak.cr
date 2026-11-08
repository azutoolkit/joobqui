module JoobQUI::ControlPlane::Migrations
  # How many check-ins in a row saw more installations of a deployment than its licence's limit: the copy signal is
  # raised from the second, so one late report of a stopped installation does not raise it. Also puts back the unused
  # `licensed_enrollment_codes` where an early build of 20261108000004 dropped it (replicas of the previous release still
  # delete from it during a rolling deploy).
  class InstanceLimitStreak < CQL::Migration(20261108000005_i64)
    def up
      schema.exec("ALTER TABLE licensed_deployments ADD COLUMN limit_exceeded_checkins INTEGER NOT NULL DEFAULT 0")
      schema.exec(<<-SQL)
        CREATE TABLE IF NOT EXISTS licensed_enrollment_codes (
          code_hash TEXT PRIMARY KEY,
          organization_id UUID NOT NULL,
          deployment_id UUID NOT NULL,
          challenge TEXT NOT NULL,
          sealed_license TEXT NOT NULL,
          expires_at TIMESTAMPTZ NOT NULL,
          secret_hash TEXT,
          account_id BIGINT,
          CONSTRAINT licensed_enrollment_codes_deployment_fkey FOREIGN KEY (organization_id, deployment_id) REFERENCES licensed_deployments(organization_id, id) ON DELETE CASCADE,
          CONSTRAINT licensed_enrollment_codes_code_hash_check CHECK (length(code_hash) = 64),
          CONSTRAINT licensed_enrollment_codes_challenge_check CHECK (length(challenge) = 43)
        )
        SQL
      schema.exec("CREATE INDEX IF NOT EXISTS licensed_enrollment_codes_expiry ON licensed_enrollment_codes(expires_at)")
    end

    def down
      schema.exec("ALTER TABLE licensed_deployments DROP COLUMN limit_exceeded_checkins")
    end
  end
end
