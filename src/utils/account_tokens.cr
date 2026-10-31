require "digest/sha256"
require "random/secure"

module JoobQUI
  # Single-use secrets mailed to an address (a password reset, an email confirmation). Redis keeps only a hash of each
  # token, with the value it stands for, and the token expires; whoever holds the mail holds the token, so it is never
  # written to a log.
  class AccountTokens
    PREFIX = "joobqui:account-tokens:"

    # Deletes the token and says what it stood for and how long it had left, in one step: of any number of
    # simultaneous tries exactly one gets the value, and a token given back keeps its own expiry. nil means unknown.
    CLAIM = <<-LUA
      local value = redis.call('GET', KEYS[1])
      if not value then return {} end
      local left = redis.call('PTTL', KEYS[1])
      redis.call('DEL', KEYS[1])
      return {value, left}
      LUA

    # What a claimed token stood for and the time it had left.
    record Claim, value : String, left : Time::Span

    def initialize(@redis : ::Redis::PooledClient)
    end

    # A new token for `purpose` (reset, verify) that stands for `value`; the token is returned once, here.
    def issue(purpose : String, value : String, ttl : Time::Span) : String
      token = Random::Secure.hex(32)
      store(purpose, token, value, ttl)
      token
    end

    # Uses the token up; nil when it is unknown, used, expired, or issued for another purpose.
    def claim(purpose : String, token : String) : Claim?
      reply = @redis.eval(CLAIM, [key(purpose, token)])
      return unless reply.is_a?(Array) && reply.size == 2 # an empty reply: no such token

      left = reply[1].as(Int64)
      Claim.new(reply[0].as(String), left >= 0 ? left.milliseconds : 1.minute)
    end

    # Gives a claimed token back with the time it had left, when what it was claimed for did not happen.
    def restore(purpose : String, token : String, claim : Claim) : Nil
      store(purpose, token, claim.value, claim.left)
    end

    private def store(purpose : String, token : String, value : String, ttl : Time::Span) : Nil
      @redis.set(key(purpose, token), value, px: Math.max(ttl.total_milliseconds.to_i64, 1_i64))
    end

    private def key(purpose : String, token : String) : String
      "#{PREFIX}#{purpose}:#{Digest::SHA256.hexdigest(token.strip)}"
    end
  end
end
