# Shared declarations keep migration DDL and CQL mappings identical.
module JoobQUI::Identity
  def self.tables(schema : CQL::Schema, issuance_clock : Bool = true) : Nil
    schema.table :authly_clients do
      primary :id, UUID, auto_increment: false
      text :name, sql_type: :text
      text :secret_hash, sql_type: :text
      column :organization_id, UUID, null: true
      column :environment_id, UUID, null: true
      bigint :account_id, null: true
      text :scopes, sql_type: :text
      bigint :revision, default: 1
      timestamp :revoked_at, null: true, sql_type: :timestamptz
      timestamp :created_at, default: "CURRENT_TIMESTAMP", sql_type: :timestamptz
      foreign_key :account_id, references: :accounts, on_delete: :cascade
      foreign_key :organization_id, references: :organizations, on_delete: :cascade
      foreign_key [:organization_id, :environment_id], references: :environments, references_columns: [:organization_id, :id], on_delete: :cascade
      check_constraint "(organization_id IS NULL AND account_id IS NULL AND environment_id IS NULL AND scopes='metrics:read') OR (organization_id IS NOT NULL AND account_id IS NOT NULL)", name: "authly_clients_scope"
      index [:organization_id, :account_id], name: "authly_clients_owner"
    end
    schema.table :authly_tokens do
      primary :key_hash, String, auto_increment: false, sql_type: :text
      json :payload, default: "{}"
      timestamp :expires_at, sql_type: :timestamptz
      boolean :revoked, default: false
      index [:expires_at], name: "authly_tokens_expiry"
    end
    schema.table :authly_states do
      primary :key_hash, String, auto_increment: false, sql_type: :text
      json :payload, default: "{}"
      timestamp :expires_at, sql_type: :timestamptz
      integer :attempts, default: 0
      index [:expires_at], name: "authly_states_expiry"
    end
    schema.table :authly_external_identities do
      primary :id, UUID, auto_increment: false
      bigint :account_id
      text :issuer, sql_type: :text
      text :subject, sql_type: :text
      foreign_key :account_id, references: :accounts, on_delete: :cascade
      unique_constraint [:issuer, :subject], name: "authly_external_identity_unique"
    end
    schema.table :authly_migration do
      primary :id, Int32, auto_increment: false
      timestamp :issuance_started_at, null: true, sql_type: :timestamptz if issuance_clock
      timestamp :started_at, default: "CURRENT_TIMESTAMP", sql_type: :timestamptz
      timestamp :legacy_last_used_at, null: true, sql_type: :timestamptz
      timestamp :retired_at, null: true, sql_type: :timestamptz
      check_constraint "id=1", name: "authly_migration_singleton"
    end
  end

  def self.replay_table(schema : CQL::Schema) : Nil
    schema.table :authly_request_replays do
      primary :key_hash, String, auto_increment: false, sql_type: :text
      timestamp :expires_at, sql_type: :timestamptz
      index [:expires_at], name: "authly_request_replays_expiry"
    end
  end
end

module JoobQUI::Identity
  def self.factor_tables(schema : CQL::Schema) : Nil
    schema.table :authly_factors do
      primary :account_id, Int64, auto_increment: false
      text :secret, sql_type: :text
      boolean :enabled, default: false
      bigint :last_step, null: true
      foreign_key :account_id, references: :accounts, on_delete: :cascade
    end
    schema.table :authly_recovery_codes do
      primary :code_hash, String, auto_increment: false
      bigint :account_id
      foreign_key :account_id, references: :accounts, on_delete: :cascade
      index [:account_id], name: "authly_recovery_owner"
    end
  end
end
