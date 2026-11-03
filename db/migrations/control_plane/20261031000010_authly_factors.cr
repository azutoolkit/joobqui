require "../../../src/db/identity_schema"

module JoobQUI::ControlPlane::Migrations
  class AuthlyFactors < CQL::Migration(20261031000010_i64)
    def up
      Identity.factor_tables(schema)
      schema.authly_factors.create!
      schema.authly_recovery_codes.create!
      schema.alter :authly_factors do
        change_column :secret, String, sql_type: :text
      end
      # A database shared with the compatibility profile can already contain
      # encrypted factors. Copy ciphertext and hashes without resetting either.
      schema.exec(<<-SQL)
        DO $$ BEGIN
          IF EXISTS(SELECT 1 FROM information_schema.columns WHERE table_schema=current_schema() AND table_name='accounts' AND column_name='mfa_secret') THEN
            INSERT INTO authly_factors(account_id,secret,enabled,last_step)
            SELECT id,mfa_secret,mfa_enabled,mfa_last_step FROM accounts WHERE mfa_secret IS NOT NULL;
          END IF;
          IF to_regclass('mfa_recovery_codes') IS NOT NULL THEN
            INSERT INTO authly_recovery_codes(code_hash,account_id)
            SELECT code_hash,account_id FROM mfa_recovery_codes WHERE used_at IS NULL;
          END IF;
        END $$
        SQL
    end

    def down
      schema.authly_recovery_codes.drop!
      schema.authly_factors.drop!
    end
  end
end
