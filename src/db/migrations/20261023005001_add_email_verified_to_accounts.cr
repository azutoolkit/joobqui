module JoobQUI::Migrations
  class AddEmailVerifiedToAccounts < CQL::Migration(20261023005001_i64)
    def up
      schema.alter :accounts do
        add_column :email_verified, Bool, null: false, default: true
      end
    end

    def down
      schema.alter(:accounts) { drop_column :email_verified }
    end
  end
end
