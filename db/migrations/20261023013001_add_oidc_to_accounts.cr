module JoobQUI::Migrations
  # Who the single sign-on provider says an account is. The pair is unique, so one person at the provider cannot be tied
  # to two accounts, and a subject is only ever read together with its issuer.
  class AddOidcToAccounts < CQL::Migration(20261023013001_i64)
    def up
      schema.alter :accounts do
        add_column :oidc_issuer, String, null: true, size: 500
      end
      schema.alter :accounts do
        add_column :oidc_subject, String, null: true, size: 255
      end
      # Partial indexes are PostgreSQL-specific.
      schema.exec("CREATE UNIQUE INDEX accounts_oidc_identity ON accounts (oidc_issuer, oidc_subject) WHERE oidc_subject IS NOT NULL")
    end

    def down
      schema.alter :accounts do
        drop_index :accounts_oidc_identity
        drop_column :oidc_subject
        drop_column :oidc_issuer
      end
    end
  end
end
