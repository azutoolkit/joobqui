require "digest/sha256"
require "crypto/subtle"
require "http"

module JoobQUI::Api
  # Who is calling, and how they proved it. Cookie sessions need the CSRF header; bearer tokens do not.
  # `alive` lets a long-lived connection ask later whether the proof still holds (session expired or signed out).
  record Principal, name : String, cookie : Bool, alive : (-> Bool)? = nil do
    def alive? : Bool
      alive.try(&.call) != false
    end
  end

  abstract class Authenticator
    abstract def authenticate(context : HTTP::Server::Context) : Principal?
  end

  # `Authorization: Bearer <token>` checked against SHA-256 hashes, so the server never stores tokens.
  class BearerTokens < Authenticator
    def initialize(@hashes : Array(String))
    end

    # Comma-separated hex SHA-256 hashes, as in `JOOBQUI_API_TOKENS`.
    def self.parse(value : String?) : BearerTokens
      new((value || "").split(',').map(&.strip.downcase).reject(&.empty?))
    end

    def self.hash(token : String) : String
      Digest::SHA256.hexdigest(token)
    end

    def authenticate(context : HTTP::Server::Context) : Principal?
      header = context.request.headers["Authorization"]? || return
      return unless header.starts_with?("Bearer ")

      presented = BearerTokens.hash(header[7..].strip)
      # Compare against every hash so timing does not reveal which one matched.
      matched = @hashes.reduce(nil.as(String?)) do |found, candidate|
        Crypto::Subtle.constant_time_compare(candidate, presented) ? candidate : found
      end
      matched.try { |hash| Principal.new("token:#{hash[0, 8]}", cookie: false) }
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

  # Signing in and out with a user name and password (the app's account system).
  abstract class Credentials
    # The name the account signs in as (what `GET /session` reports), or nil when refused.
    abstract def sign_in(user : String, password : String) : String?
    abstract def sign_out(context : HTTP::Server::Context) : Nil

    # Creates an account that can then sign in. Only the app's own account system offers it.
    def sign_up(email : String, username : String, password : String) : Nil
      raise Forbidden.new("Creating accounts is not available here.", "sign_up_disabled")
    end
  end

  # No password login: only bearer tokens (or an existing session) work.
  class NoCredentials < Credentials
    def sign_in(user : String, password : String) : String?
      nil
    end

    def sign_out(context : HTTP::Server::Context) : Nil
    end
  end
end
