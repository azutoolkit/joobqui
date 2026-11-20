module JoobQUI
  # What `keyspace:migrate` needs to find in a 0.7 Redis (the move itself is `JoobQ.migrate_keyspace!`): the bare lists
  # that may be queues, and the processes that are still running.
  module KeyspaceMigrate
    # The prefixes of keys that belong to JoobQ, JoobQ Pro and this console: none of them is a queue.
    OWNED = {"joobq:", "joobqui:", "joobq_pro:"}

    def self.owned?(name : String) : Bool
      OWNED.any? { |prefix| name.starts_with?(prefix) }
    end

    # Every list outside those prefixes, sorted. 0.7 kept a queue's waiting jobs in a list named like the queue, and the
    # queue names are open-ended (`wf_activities:<task queue>`, SDK queues), so they are looked for. A Redis shared with
    # another application may hold lists that are not queues: the caller never moves one unless it was named.
    def self.found_lists(redis : ::Redis::PooledClient) : Array(String)
      found = [] of String
      cursor = "0"
      loop do
        reply = redis.command(["SCAN", cursor, "COUNT", "1000", "TYPE", "list"]).as(Array)
        cursor = reply[0].as(String)
        reply[1].as(Array).each { |key| found << key.as(String) unless owned?(key.as(String)) }
        break if cursor == "0"
      end
      found.uniq.sort!
    end

    # The processes with a live heartbeat, in either keyspace, except this one.
    def self.live_owners(store : JoobQ::RedisStore) : Set(String)
      (store.live_owners(JoobQ::Keyspace::OLD_OWNERS) + store.live_owners) - [store.owner_id]
    end
  end
end
