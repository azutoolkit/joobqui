module JoobQUI::ControlPlane::Records
  struct AuthlyClient
    include CQL::Model(UUID)
    db_context schema: SCHEMA, table: :authly_clients

    getter name : String
    getter secret_hash : String
    getter organization_id : UUID?
    getter environment_id : UUID?
    getter account_id : Int64?
    getter scopes : String
    getter revision : Int64
    getter revoked_at : Time?
    getter created_at : Time
  end

  struct AuthlyToken
    include CQL::Model(String)
    db_context schema: SCHEMA, table: :authly_tokens, primary_key: :key_hash

    getter payload : JSON::Any
    getter expires_at : Time
    getter revoked : Bool
  end

  struct AuthlyState
    include CQL::Model(String)
    db_context schema: SCHEMA, table: :authly_states, primary_key: :key_hash

    getter payload : JSON::Any
    getter expires_at : Time
    getter attempts : Int32
  end

  struct AuthlyExternalIdentity
    include CQL::Model(UUID)
    db_context schema: SCHEMA, table: :authly_external_identities

    getter account_id : Int64
    getter issuer : String
    getter subject : String
  end

  struct AuthlyMigration
    include CQL::Model(Int32)
    db_context schema: SCHEMA, table: :authly_migration

    getter issuance_started_at : Time?
    getter started_at : Time
    getter legacy_last_used_at : Time?
    getter retired_at : Time?
  end

  struct AuthlyFactor
    include CQL::Model(Int64)
    db_context schema: SCHEMA, table: :authly_factors, primary_key: :account_id

    getter secret : String
    getter enabled : Bool
    getter last_step : Int64?
  end

  struct AuthlyRecoveryCode
    include CQL::Model(String)
    db_context schema: SCHEMA, table: :authly_recovery_codes, primary_key: :code_hash

    getter account_id : Int64
  end
end
