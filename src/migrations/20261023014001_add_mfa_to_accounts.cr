module JoobQUI::Migrations
  # The second factor: a sealed TOTP secret, whether it is on and the newest step accepted (so a code cannot be used
  # twice), and one row per recovery code, kept as a hash only.
  class AddMfaToAccounts < CQL::Migration(20261023014001)
    include JoobQUI::DatabaseMigrations::ForwardOnly

    def up
      [
        "ALTER TABLE accounts ADD COLUMN IF NOT EXISTS mfa_secret TEXT",
        "ALTER TABLE accounts ADD COLUMN IF NOT EXISTS mfa_enabled BOOLEAN NOT NULL DEFAULT FALSE",
        "ALTER TABLE accounts ADD COLUMN IF NOT EXISTS mfa_last_step BIGINT",
        "CREATE TABLE IF NOT EXISTS mfa_recovery_codes (id BIGSERIAL PRIMARY KEY, account_id BIGINT NOT NULL REFERENCES accounts (id) ON DELETE CASCADE, " \
        "code_hash VARCHAR(64) NOT NULL, used_at TIMESTAMPTZ, created_at TIMESTAMPTZ NOT NULL DEFAULT now())",
        "CREATE UNIQUE INDEX IF NOT EXISTS mfa_recovery_codes_account_hash ON mfa_recovery_codes (account_id, code_hash)",
      ].each { |sql| schema.exec(sql) }
    end
  end
end
