module JoobQUI::Migrations
  class TokensCreatorAndUniqueNames < CQL::Migration(20261023004002_i64)
    def up
      schema.alter(:tokens) { add_column :created_by_account_id, Int64, null: true }
      # CQL indexes do not support expressions.
      schema.exec("CREATE UNIQUE INDEX idx_tokens_name_lower ON tokens (lower(name))")
    end

    def down
      schema.alter :tokens do
        drop_index :idx_tokens_name_lower
        drop_column :created_by_account_id
      end
    end
  end
end
