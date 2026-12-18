module JoobQUI::ControlPlane::Migrations
  class LicensedMembershipRevocation < CQL::Migration(20261031000006_i64)
    def up
      {
        {:licensed_oauth_codes, :licensed_oauth_codes_organization_id_account_id_fkey},
        {:licensed_access_tokens, :licensed_access_tokens_organization_id_account_id_fkey},
      }.each do |table, name|
        schema.alter(table) { remove_foreign_key name }
        schema.alter table do
          foreign_key [:organization_id, :account_id], references: :organization_memberships,
            references_columns: [:organization_id, :account_id], name: name, on_delete: :cascade
        end
      end
    end

    def down
      {
        {:licensed_oauth_codes, :licensed_oauth_codes_organization_id_account_id_fkey},
        {:licensed_access_tokens, :licensed_access_tokens_organization_id_account_id_fkey},
      }.each do |table, name|
        schema.alter table do
          remove_foreign_key name
          foreign_key [:organization_id, :account_id], references: :organization_memberships,
            references_columns: [:organization_id, :account_id], name: name
        end
      end
    end
  end
end
