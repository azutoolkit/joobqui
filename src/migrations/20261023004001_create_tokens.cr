module JoobQUI::Migrations
  # API tokens made by admins. `config/database.cr` creates the table on a new install; this covers an older database.
  register(20261023004001_i64, "create_tokens", [
    "CREATE TABLE IF NOT EXISTS tokens (id BIGSERIAL PRIMARY KEY, name VARCHAR(100) NOT NULL, token_hash VARCHAR(64) NOT NULL UNIQUE, " \
    "role VARCHAR(20) NOT NULL, created_by VARCHAR(255) NOT NULL, created_at TIMESTAMP NOT NULL, expires_at TIMESTAMP, " \
    "last_used_at TIMESTAMP, revoked_at TIMESTAMP)",
  ])
end
