require "../../../src/db/identity_schema"

module JoobQUI::ControlPlane::Migrations
  class AuthlyIdentity < CQL::Migration(20261031000008_i64)
    def up
      Identity.tables(schema, issuance_clock: false)
      %i[authly_clients authly_tokens authly_states authly_external_identities authly_migration].each { |name| schema.tables[name].create! }
      schema.alter :authly_clients do
        change_column :name, String, sql_type: :text
        change_column :secret_hash, String, sql_type: :text
        change_column :scopes, String, sql_type: :text
        change_column :revoked_at, Time, sql_type: :timestamptz
        change_column :created_at, Time, sql_type: :timestamptz
      end
      schema.alter :authly_tokens do
        change_column :key_hash, String, sql_type: :text
        change_column :expires_at, Time, sql_type: :timestamptz
      end
      schema.alter :authly_states do
        change_column :key_hash, String, sql_type: :text
        change_column :expires_at, Time, sql_type: :timestamptz
      end
      schema.alter :authly_external_identities do
        change_column :issuer, String, sql_type: :text
        change_column :subject, String, sql_type: :text
      end
      schema.alter :authly_migration do
        change_column :started_at, Time, sql_type: :timestamptz
        change_column :legacy_last_used_at, Time, sql_type: :timestamptz
        change_column :retired_at, Time, sql_type: :timestamptz
      end
    end

    def down
      %i[authly_migration authly_external_identities authly_states authly_tokens authly_clients].each { |name| schema.tables[name].drop! }
    end
  end
end
