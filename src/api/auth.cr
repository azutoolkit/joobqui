require "digest/sha256"
require "crypto/subtle"
require "http"

module JoobQUI::Api
  # Who is calling, and how they proved it. Cookie sessions need the CSRF header; bearer tokens do not.
  # `alive` lets a long-lived connection ask later whether the proof still holds (session expired or signed out).
  # `role` is what the caller may do; it defaults to the least. `account_id` is the account behind it (a session's, or the root of a stored token's chain); `env` marks a token from `JOOBQUI_API_TOKENS`, which belongs to no account.
  # `enrolling` marks a session whose account must still set up a second factor (see `Mfa`): it may call only the routes in
  # `Handler::ENROLMENT`.
  class Principal < Azu::Auth::Principal
    getter name : String
    getter cookie : Bool
    getter alive : (-> Bool)?
    getter role : Role
    getter account_id : Int64?
    getter env : Bool
    getter enrolling : Bool

    def initialize(@name : String, @cookie : Bool, @alive : (-> Bool)? = nil, @role : Role = Role::Viewer, @account_id : Int64? = nil, @env : Bool = false, @enrolling : Bool = false)
    end

    def alive? : Bool
      alive.try(&.call) != false
    end

    # What Azu's authentication stage reads: the name is the identity, the role wire name is the one role, a session
    # is `:cookie` (the CSRF guard protects those), and a session that must still enrol a second factor is pending.
    def id : String
      @name
    end

    def roles : Array(String)
      [@role.wire]
    end

    def auth_scheme : Symbol
      @cookie ? :cookie : :bearer
    end

    def enrolment_pending? : Bool
      @enrolling
    end

    def valid?(context : HTTP::Server::Context) : Bool
      alive?
    end
  end

  abstract class Authenticator
    abstract def authenticate(context : HTTP::Server::Context) : Principal?
  end

  # `Authorization: Bearer <token>` checked against SHA-256 hashes, so the server never stores tokens.
  class BearerTokens < Authenticator
    # A token without a role is an operator: such tokens could always act on queues and workflows, and never managed users.
    DEFAULT_ROLE = Role::Operator

    def initialize(@hashes : Array(String), @roles : Hash(String, Role) = {} of String => Role)
    end

    # Comma-separated hex SHA-256 hashes, as in `JOOBQUI_API_TOKENS`; `hash:role` gives one a role (viewer, operator
    # or admin). A role that is not one of those is the least, viewer, never the default.
    def self.parse(value : String?) : BearerTokens
      hashes = [] of String
      roles = {} of String => Role
      (value || "").split(',').each do |entry|
        hash, _, name = entry.strip.downcase.partition(':')
        hash, name = hash.strip, name.strip
        next if hash.empty?

        hashes << hash
        roles[hash] = Role.from_wire?(name) || Role::Viewer unless name.empty?
      end
      new(hashes, roles)
    end

    def self.hash(token : String) : String
      Digest::SHA256.hexdigest(token)
    end

    # The roles these tokens have (for a boot warning about tokens that cannot be made to use a second factor).
    def roles : Array(Role)
      @hashes.map { |hash| @roles[hash]? || DEFAULT_ROLE }.uniq
    end

    def authenticate(context : HTTP::Server::Context) : Principal?
      header = context.request.headers["Authorization"]? || return
      return unless header.starts_with?("Bearer ")

      presented = BearerTokens.hash(header[7..].strip)
      # Compare against every hash so timing does not reveal which one matched.
      matched = @hashes.reduce(nil.as(String?)) do |found, candidate|
        ::Crypto::Subtle.constant_time_compare(candidate, presented) ? candidate : found
      end
      matched.try { |hash| Principal.new("token:#{hash[0, 8]}", cookie: false, role: @roles[hash]? || DEFAULT_ROLE, env: true) }
    end
  end

  # The signed-in browser session; `lookup` returns who it is, or nil when signed out.
  class SessionCookie < Authenticator
    def initialize(@lookup : -> Principal?)
    end

    def authenticate(context : HTTP::Server::Context) : Principal?
      @lookup.call
    end
  end

  # The first authenticator that recognises the caller wins.
  class Authenticators < Authenticator
    def initialize(@chain : Array(Authenticator))
    end

    def authenticate(context : HTTP::Server::Context) : Principal?
      @chain.each { |a| a.authenticate(context).try { |principal| return principal } }
      nil
    end
  end

  # Hands the API's own authenticators to Azu's authentication stage (`Azu::Handler::Authentication`), which asks for a
  # principal and answers 401 before routing when there is none. The chain stays ours: environment tokens, stored
  # tokens, sessions.
  class AzuAuthenticator < Azu::Auth::Authenticator
    def initialize(@inner : Authenticator)
    end

    def authenticate(context : HTTP::Server::Context) : Azu::Auth::Principal?
      @inner.authenticate(context)
    end
  end

  # Who signed in: the name the account signs in as (what `GET /session` reports) and what it may do. `enrolling` says the
  # session may only set up its second factor for now (see `Principal`).
  record SignedIn, name : String, role : Role, enrolling : Bool = false

  # A right password for an account that has a second factor: no session yet. The caller asks for the code and then
  # `Credentials#finish_mfa_sign_in`.
  record MfaNeeded, account_id : Int64, name : String

  # Signing in and out with a user name and password (the app's account system).
  abstract class Credentials
    # Who the account is, or nil when refused.
    abstract def sign_in(user : String, password : String) : SignedIn?
    abstract def sign_out(context : HTTP::Server::Context) : Nil

    # The first step of a password sign-in. A right password for an account with a second factor is `MfaNeeded`: nothing is
    # signed in until `finish_mfa_sign_in`. The default is a plain `sign_in`.
    def begin_sign_in(user : String, password : String) : SignedIn | MfaNeeded | Nil
      sign_in(user, password)
    end

    # The second step: signs the account in (an account that went inactive meanwhile is refused with nil).
    def finish_mfa_sign_in(account_id : Int64) : SignedIn?
      nil
    end

    # Signs a person in whom the single sign-on provider vouched for (`Sso::Person`), without a password or a second factor.
    # `not_before` (unix ms) is an instant by which the account's sessions were ended just now: the new session must start after it.
    def sign_in_sso(person : Sso::Person, not_before : Int64? = nil) : SignedIn
      raise Forbidden.new("Single sign-on is not available here.", "sso_disabled")
    end

    # Whether this is the password of the account (for the routes that ask for it again before a change).
    def password_matches?(account_id : Int64, password : String) : Bool
      false
    end

    # The session of the request has set up its second factor: it is no longer limited to enrolment.
    def mfa_enrolled(context : HTTP::Server::Context) : Nil
    end

    # Creates an account with the given role that can then sign in. Only the app's own account system offers it.
    def sign_up(email : String, username : String, password : String, role : Role = Role::Viewer) : Nil
      raise Forbidden.new("Creating accounts is not available here.", "sign_up_disabled")
    end

    # Like `sign_up`, but the account stays inactive until the link mailed to it is followed (`verify_email`).
    def sign_up_unverified(email : String, username : String, password : String, role : Role = Role::Viewer) : Nil
      raise Forbidden.new("Creating accounts is not available here.", "sign_up_disabled")
    end

    # Mails a reset link to the account with this email, if there is one. Whether there is must not show: it answers
    # (and takes as long) the same either way, and never raises for an unknown address.
    def request_password_reset(email : String) : Nil
    end

    # Mails a new confirmation link to the account with this email if it still waits for one; silent otherwise.
    def resend_verification(email : String) : Nil
    end

    # Sets a new password with a token from a reset link, and ends the account's sessions. `Invalid` when the token is
    # unknown, used or expired, or the password is refused.
    def reset_password(token : String, password : String) : Nil
      raise Forbidden.new("Resetting passwords is not available here.", "reset_disabled")
    end

    # Activates the account a verification link was mailed to. `Invalid` when the token is unknown, used or expired.
    def verify_email(token : String) : Nil
      raise Forbidden.new("Confirming email addresses is not available here.", "verify_disabled")
    end
  end

  # No password login: only bearer tokens (or an existing session) work.
  class NoCredentials < Credentials
    def sign_in(user : String, password : String) : SignedIn?
      nil
    end

    def sign_out(context : HTTP::Server::Context) : Nil
    end
  end
end
