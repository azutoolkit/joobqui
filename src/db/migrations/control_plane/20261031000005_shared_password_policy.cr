require "../../migration_helpers"

module JoobQUI::ControlPlane::Migrations
  class SharedPasswordPolicy < CQL::Migration(20261031000005_i64)
    def up
      unless Database.column_exists?(schema, "accounts", "mfa_enabled")
        schema.alter :accounts do
          add_column :mfa_enabled, Bool, null: false, default: false
        end
      end
      unless Database.column_exists?(schema, "accounts", "email_verified")
        schema.alter :accounts do
          add_column :email_verified, Bool, null: false, default: true
        end
      end
    end

    def down
      raise CQL::Migrator::Error.new("Historical migration shared_password_policy is irreversible; restore a database backup")
    end
  end
end
