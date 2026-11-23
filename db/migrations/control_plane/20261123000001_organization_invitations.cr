module JoobQUI::ControlPlane::Migrations
  # An invitation to join an organization: a person joins only by accepting it, signed in to the account that owns the
  # invited address. The link's token is kept as a SHA-256 hash; `accepted_at` or `revoked_at` ends it, and so does
  # `expires_at`. The address is the one the admin typed (lower case), whether or not an account uses it.
  class OrganizationInvitations < CQL::Migration(20261123000001_i64)
    def up
      schema.table :organization_invitations do
        primary :id, UUID
        column :organization_id, UUID
        text :email, sql_type: :text
        text :role, sql_type: :text
        text :token_hash, sql_type: :text
        bigint :invited_by, null: true
        timestamp :created_at, default: "CURRENT_TIMESTAMP", sql_type: :timestamptz
        timestamp :expires_at, sql_type: :timestamptz
        timestamp :accepted_at, null: true, sql_type: :timestamptz
        timestamp :revoked_at, null: true, sql_type: :timestamptz
        foreign_key :organization_id, references: :organizations, on_delete: :cascade, name: "organization_invitations_organization_id_fkey"
        foreign_key :invited_by, references: :accounts, on_delete: :set_null, name: "organization_invitations_invited_by_fkey"
        unique_constraint [:token_hash], name: "organization_invitations_token_hash_key"
        check_constraint "role IN ('viewer','operator','admin')", name: "organization_invitations_role_check"
        check_constraint "length(email) BETWEEN 3 AND 254 AND email = lower(email)", name: "organization_invitations_email_check"
      end
      schema.organization_invitations.create!
      schema.exec("CREATE INDEX organization_invitations_pending_idx ON organization_invitations(organization_id, email) WHERE accepted_at IS NULL AND revoked_at IS NULL")
    end

    def down
      schema.exec("DROP TABLE IF EXISTS organization_invitations")
    end
  end
end
