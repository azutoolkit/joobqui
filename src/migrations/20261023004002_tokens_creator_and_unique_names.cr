module JoobQUI::Migrations
  # A token remembers the account that made it (so demoting or deactivating the account can revoke it), and a name
  # belongs to one token, compared without regard to case. `config/database.cr` has the column for new installs; the
  # unique index lives only here, because the schema DSL has no expression indexes.
  register(20261023004002_i64, "tokens_creator_and_unique_names", [
    "ALTER TABLE tokens ADD COLUMN IF NOT EXISTS created_by_account_id BIGINT",
    "CREATE UNIQUE INDEX IF NOT EXISTS idx_tokens_name_lower ON tokens (lower(name))",
  ])
end
