require "./postgres_types"

module JoobQUI::Database
  def self.table_exists?(schema : CQL::Schema, table : String) : Bool
    schema.with_connection(&.query_one("SELECT to_regclass($1) IS NOT NULL", table, as: Bool))
  end

  def self.constraint_exists?(schema : CQL::Schema, table : Symbol, name : Symbol) : Bool
    schema.with_connection do |db|
      db.query_one("SELECT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid=to_regclass($1) AND conname=$2)", table.to_s, name.to_s, as: Bool)
    end
  end

  # CQL 1.0.2 maps String (including `text`) to VARCHAR and Time to TIMESTAMP.
  # After creating an empty table through the DSL, retain the shipped PostgreSQL
  # TEXT/TIMESTAMPTZ types. Never convert the contents of an existing table.
  def self.postgres_types(schema : CQL::Schema, table : Symbol, text : Array(Symbol) = [] of Symbol, timestamptz : Array(Symbol) = [] of Symbol) : Nil
    changes = text.map { |column| "ALTER COLUMN #{column} TYPE TEXT" }
    changes.concat(timestamptz.map { |column| "ALTER COLUMN #{column} TYPE TIMESTAMPTZ" })
    schema.exec("ALTER TABLE #{table} #{changes.join(", ")}") unless changes.empty?
  end

  # Legacy releases sometimes created columns before recording their migrations.
  # Consult the live database, not the current mapping's column declarations.
  def self.column_exists?(schema : CQL::Schema, table : String, column : String) : Bool
    schema.with_connection do |db|
      db.query_one(<<-SQL, table, column, as: Bool)
        SELECT EXISTS (
          SELECT 1 FROM pg_attribute
          WHERE attrelid = to_regclass($1) AND attname = $2
            AND attnum > 0 AND NOT attisdropped
        )
        SQL
    end
  end
end
