module JoobQUI::ControlPlane::Records
  # Match PostgreSQL now() for security expirations and verification timestamps,
  # including its transaction-start semantics on a borrowed connection.
  def self.database_time(db : DB::Database | DB::Connection) : Time
    db.query_one("SELECT now()", as: Time)
  end

  module UUIDStorage
    # The PostgreSQL driver returns native UUIDs; CQL keeps UUID primary keys as strings.
    def self.from_rs(rs : DB::ResultSet) : String?
      rs.read(UUID?).try(&.to_s)
    end
  end

  module Persistence
    macro included
      def self.on(db : DB::Database | DB::Connection)
        CQL::ActiveRecord::Queryable::QueryBuilder({{@type}}).new(bound_schema(db).query.from(table))
      end

      # Explicit inserts preserve caller-supplied natural keys. CQL's create!
      # generates UUID/ULID keys, which is inappropriate for token hashes and billing IDs.
      def self.insert(db : DB::Database | DB::Connection)
        CQL::Insert.new(bound_schema(db)).into(table)
      end

      def self.update(db : DB::Database | DB::Connection)
        CQL::Update.new(bound_schema(db)).table(table)
      end

      def self.delete(db : DB::Database | DB::Connection)
        CQL::Delete.new(bound_schema(db)).from(table)
      end

      private def self.bound_schema(db : DB::Database | DB::Connection) : CQL::Schema
        JoobQUI::Database.bind(SCHEMA, db)
      end
    end
  end
end
