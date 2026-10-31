require "cql"

module JoobQUI::Migrations
  # A token remembers the account behind it (so demoting or deactivating the account can revoke what it made), and a name
  # belongs to one token, compared without regard to case. `db/schema.cr` declares the current mapping; the
  # unique index lives only here, because the schema DSL has no expression indexes.
  #
  # Tokens made before this may already share a name ignoring case, which would make the index fail and with it the
  # start of the app: the later ones are renamed first (`name #id`). The account is guessed for existing tokens from the
  # name stored in `created_by`: an email first, then a username.
  def self.tokens_creator_and_unique_names(table : String, accounts : String) : Array(String)
    [
      "ALTER TABLE #{table} ADD COLUMN IF NOT EXISTS created_by_account_id BIGINT",
      "UPDATE #{table} SET name = left(name, 90) || ' #' || id WHERE id NOT IN (SELECT MIN(id) FROM #{table} GROUP BY lower(name))",
      "UPDATE #{table} t SET created_by_account_id = a.id FROM #{accounts} a WHERE t.created_by_account_id IS NULL AND lower(t.created_by) = lower(a.email)",
      "UPDATE #{table} t SET created_by_account_id = a.id FROM #{accounts} a WHERE t.created_by_account_id IS NULL AND lower(t.created_by) = lower(a.username)",
      "CREATE UNIQUE INDEX IF NOT EXISTS idx_#{table}_name_lower ON #{table} (lower(name))",
    ]
  end

  class TokensCreatorAndUniqueNames < CQL::Migration(20261023004002_i64)
    def up
      Migrations.tokens_creator_and_unique_names("tokens", "accounts").each { |sql| schema.exec(sql) }
    end

    def down
      raise CQL::Migrator::Error.new("Historical migration tokens_creator_and_unique_names is irreversible; restore a database backup")
    end
  end
end
