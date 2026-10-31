require "../migration_helpers"

module JoobQUI::Migrations
  class AddRoleLockedToAccounts < CQL::Migration(20261023900001_i64)
    def up
      # Earlier releases could create this column before recording migrations.
      return if Database.column_exists?(schema, "accounts", "role_locked")
      schema.alter :accounts do
        add_column :role_locked, Bool, null: false, default: false
      end
    end

    def down
      raise CQL::Migrator::Error.new("Historical migration AddRoleLockedToAccounts is irreversible; restore a database backup")
    end
  end
end
