module JoobQUI
  # What `keyspace:migrate` needs to find in a 0.7 Redis (the move itself is `JoobQ.migrate_keyspace!`): the bare lists
  # that may be queues, and the processes that are still running.
  module KeyspaceMigrate
    # The prefixes of keys that belong to JoobQ, JoobQ Pro and this console: none of them is a queue.
    OWNED = {"joobq:", "joobqui:", "joobq_pro:"}

    EXPIRED_NOTE = "the new server's reaper requeues them onto the v1 list, nothing to do"

    alias Migrator = Proc(Array(String), JoobQ::RedisStore, JoobQ::Keyspace::Report)

    DEFAULT_MIGRATOR = Migrator.new { |names, store| JoobQ.migrate_keyspace!(queues: names, store: store) }

    # What runs the move: JoobQ's migration. A spec replaces it to fail half way.
    class_property migrator : Migrator = DEFAULT_MIGRATOR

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

    # The task leases of SDK workers (the gateway's `joobqui:sdk:leases`, token => deadline in ms): *open* ones have not
    # reached their deadline, *expired* ones have. The heartbeat check cannot see SDK workers, so an open lease is how a
    # run knows some are still working. An expired one is fine: only a running server's sweeper removes it, and the new
    # server's requeues the task onto the v1 list. *latest* is the last open deadline, in ms.
    record Leases, open : Int64, expired : Int64, latest : Int64?

    def self.leases(redis : ::Redis::PooledClient, now_ms : Int64 = Time.utc.to_unix_ms) : Leases
      key = Api::Resources::SdkGateway::LEASES
      open = redis.zcount(key, now_ms.to_s, "+inf")
      latest = open > 0 ? redis.zrange(key, -1, -1, with_scores: true).last?.try { |score| score.to_s.to_f.to_i64 } : nil
      Leases.new(open, redis.zcount(key, "-inf", "(#{now_ms}"), latest)
    end

    # The JoobQ processes with a live heartbeat, in either keyspace, except this one. Only a process that starts a queue
    # (`--worker`, a Pro `Worker`) registers one: the web server and the SDK workers are not seen.
    def self.live_owners(store : JoobQ::RedisStore) : Set(String)
      (store.live_owners(JoobQ::Keyspace::OLD_OWNERS) + store.live_owners) - [store.owner_id]
    end
  end
end
