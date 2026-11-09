module JoobQUI
  # Join tokens of `--worker` processes in the `worker_join_tokens` table. Only hashes are stored.
  class WorkerJoinTokenRepository < Api::WorkerJoin::Store
    # The most rows a listing shows (revoked tokens stay, as a record of what was handed out).
    LIST_LIMIT = 500

    def create(name : String, hash : String, hint : String, created_by : String, expires_at : Time?) : Api::WorkerJoin::Token
      WorkerJoinTokenRecord.create!(name: name, token_hash: hash, hint: hint, created_by: Api.clean(created_by, 255),
        created_at: Time.utc, expires_at: expires_at.try(&.to_utc)).to_api
    end

    def list : Array(Api::WorkerJoin::Token)
      WorkerJoinTokenRecord.order(id: :desc).limit(LIST_LIMIT).all.map(&.to_api)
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
      WorkerJoinTokenRecord.where("revoked_at IS NULL").all.count { |record| record.to_api.active? }
    end
  end
end
