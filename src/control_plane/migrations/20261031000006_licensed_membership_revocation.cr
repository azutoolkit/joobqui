module JoobQUI::ControlPlane::Migrations
  class LicensedMembershipRevocation < CQL::Migration(20261031000006)
    include JoobQUI::DatabaseMigrations::ForwardOnly

    def up
      schema.exec <<-SQL
        ALTER TABLE licensed_oauth_codes DROP CONSTRAINT IF EXISTS licensed_oauth_codes_organization_id_account_id_fkey
        SQL
      schema.exec <<-SQL
        ALTER TABLE licensed_oauth_codes ADD CONSTRAINT licensed_oauth_codes_organization_id_account_id_fkey FOREIGN KEY(organization_id,account_id) REFERENCES organization_memberships(organization_id,account_id) ON DELETE CASCADE
        SQL
      schema.exec <<-SQL
        ALTER TABLE licensed_access_tokens DROP CONSTRAINT IF EXISTS licensed_access_tokens_organization_id_account_id_fkey
        SQL
      schema.exec <<-SQL
        ALTER TABLE licensed_access_tokens ADD CONSTRAINT licensed_access_tokens_organization_id_account_id_fkey FOREIGN KEY(organization_id,account_id) REFERENCES organization_memberships(organization_id,account_id) ON DELETE CASCADE
        SQL
    end
  end
end
