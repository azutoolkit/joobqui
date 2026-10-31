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
