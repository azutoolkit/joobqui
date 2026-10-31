module JoobQUI::ControlPlane::Migrations
  class SharedPasswordPolicy < CQL::Migration(20261031000005_i64)
    def up
      schema.alter :accounts do
        add_column :mfa_enabled, Bool, null: false, default: false
      end
      schema.alter :accounts do
        add_column :email_verified, Bool, null: false, default: true
      end
    end

    def down
      schema.alter :accounts do
        drop_column :email_verified
        drop_column :mfa_enabled
      end
    end
  end
end
