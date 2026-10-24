module JoobQUI
  # Admin-made API tokens in the `tokens` table. Only hashes are stored.
  class TokenRepository < Api::TokenStore
    # Using a token notes the time at most this often, so a busy script does not write on every request.
    TOUCH_EVERY = 1.minute

    COLUMNS = "id, name, role, created_by, created_at, expires_at, last_used_at, revoked_at, created_by_account_id"

    def create(name : String, hash : String, role : Api::Role, created_by : String, created_by_id : Int64?, expires_at : Time?) : Api::ApiToken
      JOOBQ_DB.exec_query do |db|
        id = db.scalar("INSERT INTO tokens (name, token_hash, role, created_by, created_by_account_id, created_at, expires_at) VALUES ($1, $2, $3, $4, $5, $6, $7) RETURNING id",
          name, hash, role.wire, Api.clean(created_by, 255), created_by_id, Time.utc, expires_at.try(&.to_utc)).as(Int64)
        one(db, "WHERE id = $1", id).not_nil!
      end
    rescue ex
      raise Api::TokenStore::NameTaken.new if AccountService.unique_violation?(ex) && ex.message.to_s.includes?("name")

      raise ex
    end

    def get(id : Int64) : Api::ApiToken?
      JOOBQ_DB.exec_query { |db| one(db, "WHERE id = $1", id) }
    end

    def list(offset : Int32, limit : Int32) : Array(Api::ApiToken)
      tokens = [] of Api::ApiToken
      JOOBQ_DB.exec_query do |db|
        db.query_each("SELECT #{COLUMNS} FROM tokens ORDER BY id DESC LIMIT $1 OFFSET $2", limit.to_i64, offset.to_i64) { |rs| tokens << read(rs) }
      end
      tokens
    end

    def revoke(id : Int64) : Api::ApiToken?
      JOOBQ_DB.exec_query do |db|
        db.exec("UPDATE tokens SET revoked_at = $2 WHERE id = $1 AND revoked_at IS NULL", id, Time.utc)
        one(db, "WHERE id = $1", id)
      end
    end

    def find_active(hash : String) : Api::ActiveToken?
      JOOBQ_DB.exec_query do |db|
        found = db.query_one?("SELECT #{COLUMNS} FROM tokens WHERE token_hash = $1", hash) { |rs| {read(rs), rs.read(Int64?)} } || return
        token, owner = found
        return unless token.status == "active"

        now = Time.utc
        stale = token.last_used_at.nil? || now.to_unix_ms - token.last_used_at.not_nil! >= TOUCH_EVERY.total_milliseconds
        # Conditional, so two instances seeing the same token at once write once.
        db.exec("UPDATE tokens SET last_used_at = $2 WHERE id = $1 AND (last_used_at IS NULL OR last_used_at <= $3)", token.id, now, now - TOUCH_EVERY) if stale
        Api::ActiveToken.new(token, owner)
      end
    end

    private def one(db : DB::Connection, where : String, arg) : Api::ApiToken?
      db.query_one?("SELECT #{COLUMNS} FROM tokens #{where}", arg) { |rs| read(rs) }
    end

    private def read(rs : DB::ResultSet) : Api::ApiToken
      id, name, role, created_by = rs.read(Int64), rs.read(String), rs.read(String), rs.read(String)
      created, expires, used, revoked = rs.read(Time), rs.read(Time?), rs.read(Time?), rs.read(Time?)
      expires_ms, revoked_ms = expires.try(&.to_unix_ms), revoked.try(&.to_unix_ms)
      Api::ApiToken.new(id, name, role, created_by, created.to_unix_ms, expires_ms, used.try(&.to_unix_ms), revoked_ms, Api::ApiToken.status_of(expires_ms, revoked_ms))
    end
  end
end
