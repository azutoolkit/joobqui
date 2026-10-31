require "cql"

module JoobQUI::Migrations
  # Accounts made before roles could do everything except manage users, so they become operators, and the oldest one
  # (whoever set the app up) becomes the admin: the oldest active one, or the oldest of all when none is active. Accounts
  # made from now on default to viewer. (Changing this only affects databases that have not run the migration yet.)
  def self.add_role(table : String) : Array(String)
    [
      "ALTER TABLE #{table} ADD COLUMN IF NOT EXISTS role VARCHAR(20) NOT NULL DEFAULT 'operator'",
      "UPDATE #{table} SET role = 'admin' WHERE id = COALESCE((SELECT MIN(id) FROM #{table} WHERE active), (SELECT MIN(id) FROM #{table})) AND NOT EXISTS (SELECT 1 FROM #{table} WHERE role = 'admin')",
      "ALTER TABLE #{table} ALTER COLUMN role SET DEFAULT 'viewer'",
    ]
  end

  class AddRoleToAccounts < CQL::Migration(20261023000001_i64)
    def up
      Migrations.add_role("accounts").each { |sql| schema.exec(sql) }
    end

    def down
      raise CQL::Migrator::Error.new("Historical migration add_role_to_accounts is irreversible; restore a database backup")
    end
  end
end
