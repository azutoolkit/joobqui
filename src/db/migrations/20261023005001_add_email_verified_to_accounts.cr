require "../migration_helpers"

module JoobQUI::Migrations
  class AddEmailVerifiedToAccounts < CQL::Migration(20261023005001_i64)
    def up
      # Earlier releases could create this column before recording migrations.
      return if Database.column_exists?(schema, "accounts", "email_verified")
      schema.alter :accounts do
        add_column :email_verified, Bool, null: false, default: true
      end
    end

    def down
      raise CQL::Migrator::Error.new("Historical migration AddEmailVerifiedToAccounts is irreversible; restore a database backup")
    end
  end
end
