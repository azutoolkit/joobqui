require "digest/sha256"
require "json"
require "random/secure"

module JoobQUI::Api
  # An API token as listed: never the token itself (only its hash is kept), so a lost one is revoked and replaced.
  # `status` is `active`, `expired` or `revoked`, as of the moment of the listing. Times are unix milliseconds.
  @[JSON::Serializable::Options(emit_nulls: true)]
  record ApiToken, id : Int64, name : String, role : String, created_by : String, created_at : Int64,
    expires_at : Int64?, last_used_at : Int64?, revoked_at : Int64?, status : String do
    include JSON::Serializable

    def self.status_of(expires_at : Int64?, revoked_at : Int64?, now : Int64 = Time.utc.to_unix_ms) : String
      return "revoked" if revoked_at
      return "expired" if expires_at && expires_at <= now

      "active"
    end
  end

  # A token that checks out, with the account at the root of the chain that made it (nil when an environment token
  # started the chain). Tokens it creates carry the same owner, so revoking the owner's tokens revokes the chain.
  record ActiveToken, token : ApiToken, owner : Int64?

  # What creating a token answers: the token's details and, this one time, the token itself.
  record CreatedToken, token : ApiToken, secret : String do
    include JSON::Serializable
  end

  # Tokens that admins create, list and revoke. The store keeps SHA-256 hashes only.
  abstract class TokenStore
    # Two tokens cannot share a name (compared without regard to case), so the name in the audit log says which one.
    class NameTaken < Exception
      def initialize
        super("A token with that name already exists.")
      end
    end

    # `created_by` is the creator's name; `created_by_id` the account at the root of the chain that made it (a token's
    # children inherit its owner), so a demoted or deactivated account's whole chain of tokens can be revoked.
    abstract def create(name : String, hash : String, role : Role, created_by : String, created_by_id : Int64?, expires_at : Time?) : ApiToken
    abstract def list(offset : Int32, limit : Int32) : Array(ApiToken)
    # One token by id, without noting a use; nil when there is none.
    abstract def get(id : Int64) : ApiToken?
    # Revokes the token (revoking twice keeps the first time); nil when there is no such token.
    abstract def revoke(id : Int64) : ApiToken?
    # The token with this hash if it is neither revoked nor expired. Using a token notes the time, at most once a minute.
    abstract def find_active(hash : String) : ActiveToken?
  end

  # Keeps tokens in memory; for specs.
  class MemoryTokenStore < TokenStore
    getter tokens = [] of ApiToken
    getter hashes = {} of Int64 => String
    getter creators = {} of Int64 => Int64?
    getter writes = 0
    getter lookups = 0
    property fail = false
    @next = 0_i64

    def create(name : String, hash : String, role : Role, created_by : String, created_by_id : Int64?, expires_at : Time?) : ApiToken
      raise NameTaken.new if @tokens.any? { |t| t.name.downcase == name.downcase }

      @next += 1
      token = ApiToken.new(@next, name, role.wire, created_by, Time.utc.to_unix_ms, expires_at.try(&.to_unix_ms), nil, nil, "active")
      @hashes[@next] = hash
      @creators[@next] = created_by_id
      @tokens << token
      token
    end

    def list(offset : Int32, limit : Int32) : Array(ApiToken)
      @tokens.reverse.skip(offset).first(limit).map { |t| with_status(t) }
    end

    def get(id : Int64) : ApiToken?
      raise "token store down" if @fail

      @tokens.find { |t| t.id == id }.try { |t| with_status(t) }
    end

    def revoke(id : Int64) : ApiToken?
      index = @tokens.index { |t| t.id == id } || return
      old = @tokens[index]
      @tokens[index] = ApiToken.new(old.id, old.name, old.role, old.created_by, old.created_at, old.expires_at, old.last_used_at, old.revoked_at || Time.utc.to_unix_ms, "revoked")
      with_status(@tokens[index])
    end

    def find_active(hash : String) : ActiveToken?
      raise "token store down" if @fail

      @lookups += 1
      id = @hashes.key_for?(hash) || return
      index = @tokens.index! { |t| t.id == id }
      token = with_status(@tokens[index])
      return unless token.status == "active"

      now = Time.utc.to_unix_ms
      if (last = token.last_used_at).nil? || now - last >= 60_000
        @writes += 1
        @tokens[index] = ApiToken.new(token.id, token.name, token.role, token.created_by, token.created_at, token.expires_at, now, nil, "active")
      end
      ActiveToken.new(with_status(@tokens[index]), @creators[id]?)
    end

    # Lets a spec say a token was last used a while ago, or expires at another time.
    def replace(id : Int64, **changes) : Nil
      index = @tokens.index! { |t| t.id == id }
      old = @tokens[index]
      @tokens[index] = old.copy_with(**changes)
    end

    private def with_status(t : ApiToken) : ApiToken
      t.copy_with(status: ApiToken.status_of(t.expires_at, t.revoked_at))
    end
  end

  # `Authorization: Bearer <token>` checked against the tokens admins created. It comes after the environment
  # tokens in the chain, so those keep working when the database does not answer.
  #
  # A token that does not look like one we issue never reaches the database, and one the database did not know is
  # remembered for a few seconds, so a flood of guesses costs a little bounded memory rather than queries. A token that
  # works is not remembered: revoking it takes effect at once.
  class StoredTokens < Authenticator
    FORMAT    = /\Ajq_[0-9a-f]{64}\z/
    MISS_TTL  = 5.seconds
    MISS_MAX  = 1_000
    LOG_EVERY = 30.seconds

    # `throttle` counts the well-formed guesses a client makes that match no token (distinct ones: a repeat is answered
    # from the miss cache); past its limit that client's bearer tokens are not looked up at all until the window passes.
    # `blocked` says whether the account that owns a token may not use tokens yet (its role must have a second factor and it has
    # none); such a token is treated as no token. `refused` is told, at most once a minute per token, so it can be audited.
    def initialize(@store : TokenStore, @throttle : LoginThrottle = LoginThrottle.new(limit: 30, window: 1.minute),
                   @blocked : (Int64 -> Bool)? = nil, @refused : (ApiToken, String -> Nil)? = nil)
      @refusals = {} of Int64 => Time::Instant
      @misses = {} of String => Time::Instant
      @logged_at = nil.as(Time::Instant?)
      @mutex = Sync::Mutex.new
    end

    def authenticate(context : HTTP::Server::Context) : Principal?
      header = context.request.headers["Authorization"]? || return
      return unless header.starts_with?("Bearer ")

      presented = header[7..].strip
      return unless FORMAT.matches?(presented)

      hash = BearerTokens.hash(presented)
      return if missed?(hash)

      client = Api.client_network(Request.new(context, {} of String => String).client)
      return if @throttle.retry_after(client)

      found = @store.find_active(hash)
      unless found
        miss(hash)
        @throttle.failed(client)
        return
      end

      token = found.token
      owner = found.owner
      if blocked?(owner)
        note_refusal(token)
        return
      end

      role = Role.from_wire?(token.role) || Role::Viewer
      Principal.new("token:#{token.name}", cookie: false, role: role, alive: -> { still_valid?(token.id, role) && !blocked?(owner) }, account_id: owner)
    rescue ex
      log_down(ex)
      nil
    end

    private def blocked?(owner : Int64?) : Bool
      gate = @blocked
      !!(owner && gate && gate.call(owner))
    end

    private def note_refusal(token : ApiToken) : Nil
      now = Time.instant
      due = @mutex.synchronize do
        @refusals.clear if @refusals.size >= MISS_MAX
        last = @refusals[token.id]?
        next false if last && now - last < 1.minute

        @refusals[token.id] = now
        true
      end
      @refused.try(&.call(token, "mfa_enrolment_required")) if due
    end

    # For a long-lived connection: the token must still be active and keep the role it opened with. If the store cannot
    # say, assume yes: a blip must not cut every socket (the next check asks again).
    private def still_valid?(id : Int64, role : Role) : Bool
      token = @store.get(id)
      !token.nil? && token.status == "active" && token.role == role.wire
    rescue ex
      log_down(ex)
      true
    end

    private def missed?(hash : String) : Bool
      @mutex.synchronize do
        expires = @misses[hash]? || next false
        next true if Time.instant < expires

        @misses.delete(hash)
        false
      end
    end

    private def miss(hash : String) : Nil
      @mutex.synchronize do
        @misses.clear if @misses.size >= MISS_MAX
        @misses[hash] = Time.instant + MISS_TTL
      end
    end

    # A database that is down fails every token check: say so now and then, not once per request.
    private def log_down(ex : Exception) : Nil
      now = Time.instant
      due = @mutex.synchronize do
        last = @logged_at
        next false if last && now - last < LOG_EVERY

        @logged_at = now
        true
      end
      Handler::Log.error(exception: ex) { "Could not check a stored API token; treating the caller as unauthenticated (logged at most every #{LOG_EVERY.total_seconds.to_i}s)" } if due
    end
  end

  # An account as the admin pages list it.
  @[JSON::Serializable::Options(emit_nulls: true)]
  record Member, id : Int64, email : String, username : String, role : String, active : Bool, created_at : Int64 do
    include JSON::Serializable
  end

  # What a change to an account did: the account now, how many tokens it had made that were revoked with it, and whether
  # its sessions could be ended (false: they may stay open until they expire).
  # `previous` is the role (or `active`/`inactive`) the account had under the lock, for the audit text.
  record Changed, member : Member, revoked_tokens : Int32 = 0, sessions_ended : Bool = true, previous : String = ""

  # The accounts an admin manages.
  abstract class Directory
    # Refusing to demote or deactivate the only active admin: nobody would be left to manage access.
    class LastAdmin < Exception
      def initialize
        super("This is the last active admin; make another account an admin first.")
      end
    end

    class NotFound < Exception
    end

    # The account would not be valid after the change.
    class Invalid < Exception
    end

    abstract def list(offset : Int32, limit : Int32) : Array(Member)
    abstract def find(id : Int64) : Member?
    # Both end the account's sessions, and a demotion or deactivation revokes the tokens the account made. They raise
    # `LastAdmin` rather than leave no active admin, and `NotFound` for an account that is not there.
    abstract def change_role(id : Int64, role : Role, locked : Bool = false) : Changed
    abstract def set_active(id : Int64, active : Bool) : Changed
  end

  # Keeps accounts in memory; for specs.
  class MemoryDirectory < Directory
    getter members = [] of Member
    getter ended = [] of Int64 # accounts whose sessions were ended
    # How many tokens each account has made (a spec sets it; a demotion or deactivation revokes them).
    getter tokens = {} of Int64 => Int32

    def add(email : String, role : Role = Role::Viewer, active : Bool = true) : Member
      Member.new(@members.size.to_i64 + 1, email, email.partition('@').first, role.wire, active, Time.utc.to_unix_ms).tap { |m| @members << m }
    end

    def list(offset : Int32, limit : Int32) : Array(Member)
      @members.skip(offset).first(limit)
    end

    def find(id : Int64) : Member?
      @members.find { |m| m.id == id }
    end

    getter locked = [] of Int64 # accounts whose role an admin set by hand

    def change_role(id : Int64, role : Role, locked : Bool = false) : Changed
      @locked << id if locked
      update(id) do |m|
        raise LastAdmin.new if m.role == "admin" && role != Role::Admin && m.active && last_admin?(m)

        {m.copy_with(role: role.wire), (Role.from_wire?(m.role) || Role::Viewer).value > role.value, m.role}
      end
    end

    def set_active(id : Int64, active : Bool) : Changed
      update(id) do |m|
        raise LastAdmin.new if !active && m.role == "admin" && m.active && last_admin?(m)

        {m.copy_with(active: active), !active, m.active ? "active" : "inactive"}
      end
    end

    private def last_admin?(member : Member) : Bool
      @members.none? { |m| m.id != member.id && m.role == "admin" && m.active }
    end

    private def update(id : Int64, & : Member -> {Member, Bool, String}) : Changed
      index = @members.index { |m| m.id == id } || raise NotFound.new("No such account")
      changed, demoted, previous = yield @members[index]
      @members[index] = changed
      @ended << id
      Changed.new(changed, demoted ? (@tokens.delete(id) || 0) : 0, previous: previous)
    end
  end
end
