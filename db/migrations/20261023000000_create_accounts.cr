require "cql"

module JoobQUI::Migrations
  class CreateAccounts < CQL::Migration(20261023000000_i64)
    def up
      schema.table :accounts do
        primary :id, Int64
        varchar :email, size: 255, unique: true
        varchar :password_hash, size: 255
        varchar :username, size: 100
        boolean :active, default: false
        timestamps
      end
      schema.accounts.create!
    end

    def down
      schema.accounts.drop!
    end
  end
end
