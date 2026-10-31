require "cql"

module JoobQUI::Migrations
  # Previously created outside the migration history. IF NOT EXISTS adopts an
  # existing table; fresh installs then apply the same versioned changes.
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
      raise CQL::Migrator::Error.new("Historical accounts may predate this migration; restore a database backup")
    end
  end
end
