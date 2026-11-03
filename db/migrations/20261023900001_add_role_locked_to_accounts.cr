module JoobQUI::Migrations
  class AddRoleLockedToAccounts < CQL::Migration(20261023900001_i64)
    def up
      schema.alter :accounts do
        add_column :role_locked, Bool, null: false, default: false
      end
    end

    def down
      schema.alter(:accounts) { drop_column :role_locked }
    end
  end
end
