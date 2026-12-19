module JoobQUI::Api::WorkerJoin
  # A join token: `jq_join_` and 32 random bytes in hex. It is shown once, when it is made; only its SHA-256 is kept.
  PREFIX     = "jq_join_"
  FORMAT     = /\Ajq_join_[0-9a-f]{64}\z/
  HINT_CHARS = 4
  # Join tokens that may be usable at once (not revoked, not expired).
  MAX_ACTIVE =  50
  MAX_DAYS   = 365
  # Revoked and expired tokens a listing shows after the active ones (the most recent), as a record of what was handed
  # out.
  HISTORY = 200
  # A token's use is written down at most this often (the worker asks every minute).
  TOUCH_EVERY = 1.minute

  # A join token as listed: never the token, only its first characters. Times are unix milliseconds; `status` is
  # `active`, `expired` or `revoked` as of the listing.
  @[JSON::Serializable::Options(emit_nulls: true)]
  record Token, id : Int64, name : String, hint : String, created_by : String, created_at : Int64, expires_at : Int64?,
    last_used_at : Int64?, last_used_from : String?, revoked_at : Int64?, status : String do
    include JSON::Serializable

    def self.of(id : Int64, name : String, hint : String, created_by : String, created_at : Time, expires_at : Time?,
                last_used_at : Time?, last_used_from : String?, revoked_at : Time?, now : Time = Time.utc) : Token
      expires = expires_at.try(&.to_unix_ms)
      revoked = revoked_at.try(&.to_unix_ms)
      new(id, name, hint, created_by, created_at.to_unix_ms, expires, last_used_at.try(&.to_unix_ms), last_used_from,
        revoked, ApiToken.status_of(expires, revoked, now.to_unix_ms))
    end

    def active? : Bool
      status == "active"
    end
  end

  # What making a token answers: the token's details, the token itself (this one time) and the address the worker
  # should be given (`JOOBQUI_PUBLIC_URL`, when the server has one).
  @[JSON::Serializable::Options(emit_nulls: true)]
  record Created, token : Token, secret : String, url : String? do
    include JSON::Serializable
  end

  # What a worker is sent (`GET /api/v1/worker-join/config`), version 1: the settings it reads (the Redis connection,
  # the job payload keys, `Settings::Catalog.worker_names`), the licence's signed part (the JWT, never the deployment's
  # check-in secret) and the JoobQ Pro key the web process holds (only a worker built before 0.9.0 uses it). Nothing else.
  @[JSON::Serializable::Options(emit_nulls: true)]
  record Bundle, v : Int32, values : Hash(String, String), licence : String?, pro : String? do
    include JSON::Serializable

    VERSION = 1

    def self.build(values : Hash(String, String), licence : String?, pro : String?) : Bundle
      allowed = ::JoobQUI::Settings::Catalog.worker_names
      new(VERSION, values.select { |name, value| allowed.includes?(name) && !value.strip.empty? }, licence.try(&.presence), pro.try(&.presence))
    end

    # A strong validator of the whole bundle, so any change in it (a setting, a renewed licence or Pro key) is seen.
    def etag : String
      %("#{Digest::SHA256.hexdigest(canonical)[0, 32]}")
    end

    private def canonical : String
      JSON.build do |json|
        json.object do
          json.field "v", v
          json.field "values" { json.object { values.keys.sort!.each { |name| json.field name, values[name] } } }
          json.field "licence", licence
          json.field "pro", pro
        end
      end
    end
  end

  # How the self-hosted server serves workers that join by token: where the tokens are, what a worker is sent, and
  # whether this process serves HTTPS itself.
  record Setup, store : Store, bundle : Proc(Bundle), tls : Bool = false

  # A token found by its hash, with the stored hash (compared again in constant time by the caller).
  record Found, token : Token, hash : String

  # Where the tokens are kept: `WorkerJoinTokenRepository` (PostgreSQL), `MemoryStore` for specs. Hashes only.
  abstract class Store
    # Makes a token unless *max_active* are active already (nil then): counted and inserted in one step.
    abstract def create(name : String, hash : String, hint : String, created_by : String, expires_at : Time?, max_active : Int32) : Token?
    # Every active token, newest first, then the `HISTORY` most recent revoked or expired ones.
    abstract def list : Array(Token)
    # Revokes the token (a second revoke keeps the first time); nil when there is no such token.
    abstract def revoke(id : Int64) : Token?
    # The token with this hash, whatever its status; nil when there is none.
    abstract def find(hash : String) : Found?
    # Notes a use (time and client) unless one was noted less than `TOUCH_EVERY` ago.
    abstract def touch(id : Int64, from : String, now : Time = Time.utc) : Nil
    abstract def active_count : Int32
  end

  class MemoryStore < Store
    @rows = [] of {Token, String}
    @next = 0_i64
    @lock = Sync::Mutex.new
    getter touches = 0
    # How many lookups were made (specs: a refused flood never reaches the store).
    getter finds = 0

    def create(name : String, hash : String, hint : String, created_by : String, expires_at : Time?, max_active : Int32) : Token?
      @lock.synchronize do
        return nil if @rows.count { |row| fresh(row[0]).active? } >= max_active
        @next += 1
        token = Token.of(@next, name, hint, created_by, Time.utc, expires_at, nil, nil, nil)
        @rows << {token, hash}
        token
      end
    end

    def list : Array(Token)
      @lock.synchronize do
        active, history = @rows.reverse.map { |row| fresh(row[0]) }.partition(&.active?)
        active + history.first(HISTORY)
      end
    end

    def revoke(id : Int64) : Token?
      @lock.synchronize do
        index = @rows.index { |row| row[0].id == id } || return nil
        token, hash = @rows[index]
        @rows[index] = {token.copy_with(revoked_at: token.revoked_at || Time.utc.to_unix_ms), hash}
        fresh(@rows[index][0])
      end
    end

    def find(hash : String) : Found?
      @lock.synchronize do
        @finds += 1
        row = @rows.find { |item| item[1] == hash } || return nil
        Found.new(fresh(row[0]), row[1])
      end
    end

    def touch(id : Int64, from : String, now : Time = Time.utc) : Nil
      @lock.synchronize do
        index = @rows.index { |row| row[0].id == id } || return
        token, hash = @rows[index]
        last = token.last_used_at
        next if last && now.to_unix_ms - last < TOUCH_EVERY.total_milliseconds
        @touches += 1
        @rows[index] = {token.copy_with(last_used_at: now.to_unix_ms, last_used_from: from), hash}
      end
    end

    def active_count : Int32
      @lock.synchronize { @rows.count { |row| fresh(row[0]).active? } }
    end

    # Specs: change a token (expire it, age its last use).
    def replace(id : Int64, **changes) : Nil
      @lock.synchronize do
        index = @rows.index! { |row| row[0].id == id }
        token, hash = @rows[index]
        @rows[index] = {token.copy_with(**changes), hash}
      end
    end

    private def fresh(token : Token) : Token
      token.copy_with(status: ApiToken.status_of(token.expires_at, token.revoked_at))
    end
  end
end
