module JoobQUI
  # A 0.8 process on a Redis that still holds the keys of JoobQ 0.7 reads it as empty: no queue has a job, no counter a
  # value, and nothing says why. At the start it looks for those keys and says so in the log.
  module KeyspaceCheck
    Log = ::Log.for("joobqui.keyspace")

    # True when it found old keys and logged an error. It never stops the start: a Redis that cannot be asked is the
    # start's own problem.
    def self.run(store : JoobQ::RedisStore = JoobQ::RedisStore.instance, queues : Array(String) = JoobQ.queues.keys) : Bool
      old = JoobQ::Keyspace.legacy_keys(store.redis, queues)
      return false if old.empty?

      Log.error { "Redis still holds keys from before JoobQ 0.8 (#{old.size}, for example #{old.first[0].inspect}): this version reads only joobq:v1:*, so queues, jobs and counters look empty. Stop every process, run `joobqui-selfhosted keyspace:migrate --dry-run`, then `keyspace:migrate`, and start again." }
      true
    rescue ex
      Log.warn { "Could not check Redis for keys from before JoobQ 0.8: #{ex.class}" }
      false
    end
  end
end
