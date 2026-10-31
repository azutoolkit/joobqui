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

  # What claiming an invite yields: the time it had left and the role the new account gets.
  record InviteClaim, left : Time::Span, role : Role

  # One-use sign-up invite codes, for `JOOBQUI_SIGNUP=invite`. Redis keeps only a hash of each code (its value is the
  # role the account will get), and a code expires.
  class Invites
    PREFIX = "joobqui:invites:"
    TTL    = 7.days

    # Deletes the code and says how long it had left and which role it carried, in one step: two sign-ups cannot
    # share a code, and a code given back keeps its own expiry. -2 means there was no such code.
    CLAIM = <<-LUA
      local left = redis.call('PTTL', KEYS[1])
      local role = redis.call('GET', KEYS[1])
      if redis.call('DEL', KEYS[1]) == 1 then return {left, role} end
      return {-2, ''}
      LUA

    def initialize(@redis : ::Redis::PooledClient)
    end

    def create(ttl : Time::Span = TTL, role : Role = Role::Viewer) : String
      code = Random::Secure.hex(16)
      store(code, ttl, role)
      code
    end

    # Uses the code up; nil when it is unknown, used or expired. A code from before roles carried none: viewer.
    def claim(code : String) : InviteClaim?
      reply = @redis.eval(CLAIM, [key(code)]).as(Array)
      left = reply[0].as(Int64)
      return if left == -2

      InviteClaim.new(left >= 0 ? left.milliseconds : TTL, Role.from_wire?(reply[1].as?(String)) || Role::Viewer)
    end

    # Gives a claimed code back, when the sign-up it was claimed for did not happen.
    def restore(code : String, claim : InviteClaim) : Nil
      store(code, claim.left, claim.role)
    end

    private def store(code : String, ttl : Time::Span, role : Role) : Nil
      @redis.set(key(code), role.wire, px: Math.max(ttl.total_milliseconds.to_i64, 1_i64))
    end

    private def key(code : String) : String
      PREFIX + Digest::SHA256.hexdigest(code.strip)
    end
  end
end
