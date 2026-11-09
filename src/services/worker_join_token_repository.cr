module JoobQUI
  # Join tokens of `--worker` processes in the `worker_join_tokens` table. Only hashes are stored.
  class WorkerJoinTokenRepository < Api::WorkerJoin::Store
    # The advisory lock that makes counting the active tokens and adding one a single step across instances.
    LOCK   = 7_426_121_019_i64
    GATE   = Sync::Mutex.new
    ACTIVE = "revoked_at IS NULL AND (expires_at IS NULL OR expires_at > now())"

    def create(name : String, hash : String, hint : String, created_by : String, expires_at : Time?,
               max_active : Int32) : Api::WorkerJoin::Token?
      id = nil.as(Int64?)
      GATE.synchronize do
        JOOBQ_DB.transaction do |tx|
          connection = tx.connection
          connection.exec("SELECT pg_advisory_xact_lock($1)", LOCK)
          active = connection.query_one("SELECT count(*) FROM worker_join_tokens WHERE #{ACTIVE}", as: Int64)
          if active < max_active
            id = connection.query_one("INSERT INTO worker_join_tokens (name, token_hash, hint, created_by, created_at, expires_at) " \
                                      "VALUES ($1, $2, $3, $4, $5, $6) RETURNING id",
              name, hash, hint, Api.clean(created_by, 255), Time.utc, expires_at.try(&.to_utc), as: Int64)
          end
        end
      end
      id.try { |made| WorkerJoinTokenRecord.find(made).try(&.to_api) }
    end

    def list : Array(Api::WorkerJoin::Token)
      active = WorkerJoinTokenRecord.where("revoked_at IS NULL AND (expires_at IS NULL OR expires_at > now())").order(id: :desc).all
      history = WorkerJoinTokenRecord.where("revoked_at IS NOT NULL OR (expires_at IS NOT NULL AND expires_at <= now())")
        .order(id: :desc).limit(Api::WorkerJoin::HISTORY).all
      (active + history).map(&.to_api)
    end

    def revoke(id : Int64) : Api::WorkerJoin::Token?
      WorkerJoinTokenRecord.update_by(
        {:id => id, :revoked_at => nil} of Symbol => DB::Any,
        {:revoked_at => Time.utc} of Symbol => DB::Any)
      WorkerJoinTokenRecord.find(id).try(&.to_api)
    end

    def find(hash : String) : Api::WorkerJoin::Found?
      record = WorkerJoinTokenRecord.find_by(token_hash: hash) || return nil
      Api::WorkerJoin::Found.new(record.to_api, record.token_hash)
    end

    def touch(id : Int64, from : String, now : Time = Time.utc) : Nil
      since = now - Api::WorkerJoin::TOUCH_EVERY
      # Conditional, so instances seeing the same worker write once a minute between them.
      WorkerJoinTokenRecord.update_where(last_used_at: now, last_used_from: Api.clean(from, 64)) do |row|
        (row.id == id) & (row.last_used_at.null | (row.last_used_at <= since))
      end
    end

    def active_count : Int32
      JOOBQ_DB.with_connection { |connection| connection.query_one("SELECT count(*) FROM worker_join_tokens WHERE #{ACTIVE}", as: Int64) }.to_i
    end
  end
end
