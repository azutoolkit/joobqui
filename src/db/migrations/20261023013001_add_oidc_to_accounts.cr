require "../migration_helpers"

module JoobQUI::Migrations
  # Who the single sign-on provider says an account is. The pair is unique, so one person at the provider cannot be tied
  # to two accounts, and a subject is only ever read together with its issuer.
  class AddOidcToAccounts < CQL::Migration(20261023013001_i64)
    def up
      unless Database.column_exists?(schema, "accounts", "oidc_issuer")
        schema.alter :accounts do
          add_column :oidc_issuer, String, null: true, size: 500
        end
      end
      unless Database.column_exists?(schema, "accounts", "oidc_subject")
        schema.alter :accounts do
          add_column :oidc_subject, String, null: true, size: 255
        end
      end
      # Partial indexes are PostgreSQL-specific.
      schema.exec("CREATE UNIQUE INDEX IF NOT EXISTS accounts_oidc_identity ON accounts (oidc_issuer, oidc_subject) WHERE oidc_subject IS NOT NULL")
    end

    def down
      raise CQL::Migrator::Error.new("Historical migration add_oidc_to_accounts is irreversible; restore a database backup")
    end
  end
end
