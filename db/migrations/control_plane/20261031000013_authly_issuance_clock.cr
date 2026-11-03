module JoobQUI::ControlPlane::Migrations
  class AuthlyIssuanceClock < CQL::Migration(20261031000013_i64)
    def up
      schema.alter(:authly_migration) { add_column :issuance_started_at, Time, null: true, sql_type: :timestamptz }
      schema.exec("UPDATE authly_migration SET issuance_started_at=started_at WHERE EXISTS(SELECT 1 FROM authly_tokens WHERE payload->>'token_type'='access_token')")
    end

    def down
      schema.alter(:authly_migration) { drop_column :issuance_started_at }
    end
  end
end
