module JoobQUI::Migrations
  # Accounts that exist already were let in without a confirmed address, and stay in: they count as verified. Only
  # accounts made while `JOOBQUI_REQUIRE_EMAIL_VERIFICATION` is on start unverified.
  class AddEmailVerifiedToAccounts < CQL::Migration(20261023005001)
    include JoobQUI::DatabaseMigrations::ForwardOnly

    def up
      [
        "ALTER TABLE accounts ADD COLUMN IF NOT EXISTS email_verified BOOLEAN NOT NULL DEFAULT TRUE",
      ].each { |sql| schema.exec(sql) }
    end
  end
end
