module JoobQUI
  # Signed-out sessions. The session cookie carries everything the server knows, so without this a copied
  # cookie would keep working until it expires. Signing out records the session id here until then, and
  # requests carrying it are treated as signed out.
  #
  # Both calls raise `Redis::Error` when Redis cannot answer: callers decide what that means (a sign-out
  # that could not be recorded must not look successful; a check that could not be made must not destroy
  # the session it was checking).
  module SessionRevocations
    PREFIX = "joobqui:revoked:"

    class_property source : -> Redis::PooledClient = -> { JoobQ::RedisStore.instance.redis }

    def self.revoke(session_id : String, expires_at : Time) : Nil
      seconds = (expires_at - Time.local).total_seconds.ceil.to_i
      return if seconds <= 0 # already expired: nothing left to revoke

      source.call.setex(PREFIX + session_id, seconds, "1")
    end

    def self.revoked?(session_id : String) : Bool
      source.call.exists(PREFIX + session_id) > 0
    end
  end
end
