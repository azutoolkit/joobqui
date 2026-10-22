module JoobQUI
  # Signed-out sessions. The session cookie carries everything the server knows, so without this a copied
  # cookie would keep working until it expires. Signing out records the session id here until then, and
  # requests carrying it are treated as signed out.
  module SessionRevocations
    PREFIX = "joobqui:revoked:"
    Log    = ::Log.for("joobqui.session")

    def self.revoke(session_id : String, expires_at : Time) : Nil
      seconds = (expires_at - Time.local).total_seconds.ceil.to_i
      return if seconds <= 0 # already expired: nothing left to revoke

      redis.setex(PREFIX + session_id, seconds, "1")
    rescue ex
      Log.error(exception: ex) { "Could not record a signed-out session; it stays valid until it expires" }
    end

    # Fails closed: when Redis cannot be asked, the session is not trusted (the console needs Redis anyway).
    def self.revoked?(session_id : String) : Bool
      redis.exists(PREFIX + session_id) > 0
    rescue ex
      Log.error(exception: ex) { "Could not check for a signed-out session" }
      true
    end

    private def self.redis : Redis::PooledClient
      JoobQ::RedisStore.instance.redis
    end
  end
end
