module JoobQUI::Migrations
  # Who the single sign-on provider says an account is. The pair is unique, so one person at the provider cannot be tied
  # to two accounts, and a subject is only ever read together with its issuer.
  class AddOidcToAccounts < CQL::Migration(20261023013001)
    include JoobQUI::DatabaseMigrations::ForwardOnly

    def up
      [
        "ALTER TABLE accounts ADD COLUMN IF NOT EXISTS oidc_issuer VARCHAR(500)",
        "ALTER TABLE accounts ADD COLUMN IF NOT EXISTS oidc_subject VARCHAR(255)",
        "CREATE UNIQUE INDEX IF NOT EXISTS accounts_oidc_identity ON accounts (oidc_issuer, oidc_subject) WHERE oidc_subject IS NOT NULL",
      ].each { |sql| schema.exec(sql) }
    end
  end
end
