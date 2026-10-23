module JoobQUI::Migrations
  # Accounts that exist already were let in without a confirmed address, and stay in: they count as verified. Only
  # accounts made while `JOOBQUI_REQUIRE_EMAIL_VERIFICATION` is on start unverified.
  register(20261023005001_i64, "add_email_verified_to_accounts", [
    "ALTER TABLE accounts ADD COLUMN IF NOT EXISTS email_verified BOOLEAN NOT NULL DEFAULT TRUE",
  ])
end
