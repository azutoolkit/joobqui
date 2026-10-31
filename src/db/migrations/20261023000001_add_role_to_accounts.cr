module JoobQUI::Migrations
  class AddRoleToAccounts < CQL::Migration(20261023000001_i64)
    def up
      schema.alter :accounts do
        add_column :role, String, size: 20, null: false, default: "viewer"
      end
    end

    def down
      schema.alter(:accounts) { drop_column :role }
    end
  end
end
