module JoobQUI::ControlPlane::Migrations
  # The proof that a customer accepted the Terms of Service and the Privacy Policy: the version (`TERMS_VERSION`), the
  # context (`signup` at registration, `checkout` when Stripe reports the consent) and the time. One row per
  # organization, version and context. No IP address is kept. The address is the one given then, so the row still says
  # who accepted after the account's address changes; the account link goes when the account does.
  class TermsAcceptances < CQL::Migration(20261119000001_i64)
    def up
      schema.table :terms_acceptances do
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
      schema.terms_acceptances.create!
    end

    def down
      schema.exec("DROP TABLE IF EXISTS terms_acceptances")
    end
  end
end
