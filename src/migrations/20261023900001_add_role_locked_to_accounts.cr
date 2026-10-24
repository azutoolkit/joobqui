module JoobQUI::Migrations
  # A role an admin set by hand (PUT /users/:id) is not changed again by single sign-on from the provider's groups.
  register(20261023900001_i64, "add_role_locked_to_accounts", [
    "ALTER TABLE accounts ADD COLUMN IF NOT EXISTS role_locked BOOLEAN NOT NULL DEFAULT FALSE",
  ])
end
