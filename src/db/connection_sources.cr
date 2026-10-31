require "./postgres_types"
require "pg"

module JoobQUI::Database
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
end
