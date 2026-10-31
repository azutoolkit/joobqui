require "../../migration_helpers"

module JoobQUI::ControlPlane::Migrations
  class LicensedMembershipRevocation < CQL::Migration(20261031000006_i64)
    def up
      {
        {:licensed_oauth_codes, :licensed_oauth_codes_organization_id_account_id_fkey},
        {:licensed_access_tokens, :licensed_access_tokens_organization_id_account_id_fkey},
      }.each do |table, name|
        if Database.constraint_exists?(schema, table, name)
          schema.alter(table) { drop_foreign_key name }
        end
        schema.alter table do
          foreign_key [:organization_id, :account_id], references: :organization_memberships,
            references_columns: [:organization_id, :account_id], name: name, on_delete: :cascade
        end
      end
    end

    def down
      raise CQL::Migrator::Error.new("Historical migration licensed_membership_revocation is irreversible; restore a database backup")
    end
  end
end
