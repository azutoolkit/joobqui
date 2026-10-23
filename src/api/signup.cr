require "digest/sha256"
require "random/secure"

module JoobQUI::Api
  # Who may create an account through the API (`JOOBQUI_SIGNUP`): anyone (`open`), anyone holding an invite code
  # (`invite`), or nobody (`closed`, the default, so a new deployment cannot be joined by strangers). Accounts can
  # still be made from the command line (`joobqui accounts:create`).
  enum SignUp
    Open
    Invite
    Closed

    # An unknown value is a typo, and a typo must not open the door: it reads as `closed`.
    def self.from_env(value : String? = ENV["JOOBQUI_SIGNUP"]?) : SignUp
      case text = value.try(&.strip.downcase)
      when nil, "", "closed" then Closed
      when "open"            then Open
      when "invite"          then Invite
      else
        ::Log.for("joobqui.api").warn { "JOOBQUI_SIGNUP=#{text.inspect} is not open, invite or closed; sign-up stays closed" }
        Closed
      end
    end

    # The name used on the wire and in the environment.
    def wire : String
      to_s.downcase
    end
  end

  # One-use sign-up invite codes, for `JOOBQUI_SIGNUP=invite`. Redis keeps only a hash of each code, and a code
  # expires.
  class Invites
    PREFIX = "joobqui:invites:"
    TTL    = 7.days

    # Deletes the code and says how long it had left, in one step: two sign-ups cannot share a code, and a code
    # given back keeps its own expiry. -2 means there was no such code.
    CLAIM = <<-LUA
      local left = redis.call('PTTL', KEYS[1])
      if redis.call('DEL', KEYS[1]) == 1 then return left end
      return -2
      LUA

    def initialize(@redis : Redis::PooledClient)
    end

    def create(ttl : Time::Span = TTL) : String
      code = Random::Secure.hex(16)
      store(code, ttl)
      code
    end

    # Uses the code up and returns the time it had left; nil when it is unknown, used or expired.
    def claim(code : String) : Time::Span?
      left = @redis.eval(CLAIM, [key(code)]).as(Int64)
      return if left == -2

      left >= 0 ? left.milliseconds : TTL
    end

    # Gives a claimed code back with the time it had left, when the sign-up it was claimed for did not happen.
    def restore(code : String, left : Time::Span) : Nil
      store(code, left)
    end

    private def store(code : String, ttl : Time::Span) : Nil
      @redis.set(key(code), "1", px: Math.max(ttl.total_milliseconds.to_i64, 1_i64))
    end

    private def key(code : String) : String
      PREFIX + Digest::SHA256.hexdigest(code.strip)
    end
  end
end
