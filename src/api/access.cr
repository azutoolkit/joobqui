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

  # What creating a token answers: the token's details and, this one time, the token itself.
  record CreatedToken, token : ApiToken, secret : String do
    include JSON::Serializable
  end

  # Tokens that admins create, list and revoke. The store keeps SHA-256 hashes only.
  abstract class TokenStore
    abstract def create(name : String, hash : String, role : Role, created_by : String, expires_at : Time?) : ApiToken
    abstract def list(offset : Int32, limit : Int32) : Array(ApiToken)
    # Revokes the token (revoking twice keeps the first time); nil when there is no such token.
    abstract def revoke(id : Int64) : ApiToken?
    # The token with this hash if it is neither revoked nor expired. Using a token notes the time, at most once a minute.
    abstract def find_active(hash : String) : ApiToken?
  end

  # Keeps tokens in memory; for specs.
  class MemoryTokenStore < TokenStore
    getter tokens = [] of ApiToken
    getter hashes = {} of Int64 => String
    getter writes = 0
    property fail = false
    @next = 0_i64

    def create(name : String, hash : String, role : Role, created_by : String, expires_at : Time?) : ApiToken
      @next += 1
      token = ApiToken.new(@next, name, role.wire, created_by, Time.utc.to_unix_ms, expires_at.try(&.to_unix_ms), nil, nil, "active")
      @hashes[@next] = hash
      @tokens << token
      token
    end

    def list(offset : Int32, limit : Int32) : Array(ApiToken)
      @tokens.reverse.skip(offset).first(limit).map { |t| with_status(t) }
    end

    def revoke(id : Int64) : ApiToken?
      index = @tokens.index { |t| t.id == id } || return
      old = @tokens[index]
      @tokens[index] = ApiToken.new(old.id, old.name, old.role, old.created_by, old.created_at, old.expires_at, old.last_used_at, old.revoked_at || Time.utc.to_unix_ms, "revoked")
      with_status(@tokens[index])
    end

    def find_active(hash : String) : ApiToken?
      raise "token store down" if @fail

      id = @hashes.key_for?(hash) || return
      index = @tokens.index! { |t| t.id == id }
      token = with_status(@tokens[index])
      return unless token.status == "active"

      now = Time.utc.to_unix_ms
      if (last = token.last_used_at).nil? || now - last >= 60_000
        @writes += 1
        @tokens[index] = ApiToken.new(token.id, token.name, token.role, token.created_by, token.created_at, token.expires_at, now, nil, "active")
      end
      with_status(@tokens[index])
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
  class StoredTokens < Authenticator
    def initialize(@store : TokenStore)
    end

    def authenticate(context : HTTP::Server::Context) : Principal?
      header = context.request.headers["Authorization"]? || return
      return unless header.starts_with?("Bearer ")

      token = @store.find_active(BearerTokens.hash(header[7..].strip)) || return
      Principal.new("token:#{token.name}", cookie: false, role: Role.from_wire?(token.role) || Role::Viewer)
    rescue ex
      Handler::Log.error(exception: ex) { "Could not check a stored API token; treating the caller as unauthenticated" }
      nil
    end
  end

  # An account as the admin pages list it.
  @[JSON::Serializable::Options(emit_nulls: true)]
  record Member, id : Int64, email : String, username : String, role : String, active : Bool, created_at : Int64 do
    include JSON::Serializable
  end

  # The accounts an admin manages.
  abstract class Directory
    # Refusing to demote or deactivate the only active admin: nobody would be left to manage access.
    class LastAdmin < Exception
      def initialize
        super("This is the last active admin; make another account an admin first.")
      end
    end

    abstract def list(offset : Int32, limit : Int32) : Array(Member)
    abstract def find(id : Int64) : Member?
    # Both end the account's sessions. Raise `LastAdmin` rather than leave no active admin.
    abstract def change_role(id : Int64, role : Role) : Member
    abstract def set_active(id : Int64, active : Bool) : Member
  end

  # Keeps accounts in memory; for specs.
  class MemoryDirectory < Directory
    getter members = [] of Member
    getter ended = [] of Int64 # accounts whose sessions were ended

    def add(email : String, role : Role = Role::Viewer, active : Bool = true) : Member
      Member.new(@members.size.to_i64 + 1, email, email.partition('@').first, role.wire, active, Time.utc.to_unix_ms).tap { |m| @members << m }
    end

    def list(offset : Int32, limit : Int32) : Array(Member)
      @members.skip(offset).first(limit)
    end

    def find(id : Int64) : Member?
      @members.find { |m| m.id == id }
    end

    def change_role(id : Int64, role : Role) : Member
      update(id) do |m|
        raise LastAdmin.new if m.role == "admin" && role != Role::Admin && m.active && last_admin?(m)

        m.copy_with(role: role.wire)
      end
    end

    def set_active(id : Int64, active : Bool) : Member
      update(id) do |m|
        raise LastAdmin.new if !active && m.role == "admin" && m.active && last_admin?(m)

        m.copy_with(active: active)
      end
    end

    private def last_admin?(member : Member) : Bool
      @members.none? { |m| m.id != member.id && m.role == "admin" && m.active }
    end

    private def update(id : Int64, & : Member -> Member) : Member
      index = @members.index { |m| m.id == id } || raise KeyError.new("no such account")
      @members[index] = yield @members[index]
      @ended << id
      @members[index]
    end
  end
end
