module JoobQUI
  # Signed-out sessions. The session cookie carries everything the server knows, so without this a copied
  # cookie would keep working until it expires. Signing out records the session id here until then, and
  # requests carrying it are treated as signed out.
  #
  # Changing a password ends every session of that account: `revoke_all` records when, and a session that
  # signed in at or before that moment no longer holds.
  #
  # The calls raise `Redis::Error` when Redis cannot answer: callers decide what that means (a sign-out
  # that could not be recorded must not look successful; a check that could not be made must not destroy
  # the session it was checking).
  module SessionRevocations
    PREFIX      = "joobqui:revoked:"
    USER_PREFIX = "joobqui:sessions-ended:"

    class_property source : -> ::Redis::PooledClient = -> { JoobQ::RedisStore.instance.redis }

    def self.revoke(session_id : String, expires_at : Time) : Nil
      seconds = (expires_at - Time.local).total_seconds.ceil.to_i
      return if seconds <= 0 # already expired: nothing left to revoke

      source.call.setex(PREFIX + session_id, seconds, "1")
    end

    def self.revoke_all(user_id : Int64, at : Time = Time.utc) : Nil
      source.call.setex(USER_PREFIX + user_id.to_s, (Session.config.timeout + 1.minute).total_seconds.ceil.to_i, at.to_unix_ms.to_s)
    end

    # `signed_in_at` and `user_id` are the session's own; without them only the session itself is checked.
    def self.revoked?(session_id : String, user_id : Int64? = nil, signed_in_at : Int64 = 0_i64) : Bool
      redis = source.call
      return true if redis.exists(PREFIX + session_id) > 0
      return false unless user_id

      ended = redis.get(USER_PREFIX + user_id.to_s)
      !ended.nil? && signed_in_at <= ended.to_i64
    end
  end
end
