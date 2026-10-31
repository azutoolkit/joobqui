require "cql"
require "pg"

module JoobQUI::ControlPlane::Records
  # Models borrow the caller's pool or transaction. No model opens another pool,
  # changes a global db_context, or releases a connection owned by a transaction.
  class UnboundSource < CQL::ConnectionSource
    def using_connection(& : DB::Connection -> _)
      raise CQL::Error.new("Use Record.on(db), Record.insert(db), Record.update(db), or Record.delete(db)")
    end

    def pool_stats : CQL::PoolStats
      CQL::PoolStats.new(0, 0, 0, 0)
    end

    def close : Nil
    end
  end

  class BorrowedConnection < UnboundSource
    def initialize(@connection : DB::Connection); end

    def using_connection(& : DB::Connection -> _)
      yield @connection
    end
  end

  # Match PostgreSQL now() for security expirations and verification timestamps,
  # including its transaction-start semantics on a borrowed connection.
  def self.database_time(db : DB::Database | DB::Connection) : Time
    db.query_one("SELECT now()", as: Time)
  end

  module UUIDStorage
    # crystal-pg returns native UUIDs; CQL keeps UUID primary keys as strings.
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
        source = db.is_a?(DB::Database) ? CQL::DatabaseSource.new(db) : BorrowedConnection.new(db)
        bound = CQL::Schema.new(:control_plane, SCHEMA.uri, CQL::Adapter::Postgres, source: source)
        bound.tables.merge!(SCHEMA.tables)
        bound
      end
    end
  end
end
