module JoobQUI::Migrations
  # A role an admin set by hand (PUT /users/:id) is not changed again by single sign-on from the provider's groups.
  class AddRoleLockedToAccounts < CQL::Migration(20261023900001)
    include JoobQUI::DatabaseMigrations::ForwardOnly

    def up
      [
        "ALTER TABLE accounts ADD COLUMN IF NOT EXISTS role_locked BOOLEAN NOT NULL DEFAULT FALSE",
      ].each { |sql| schema.exec(sql) }
    end
  end
end
