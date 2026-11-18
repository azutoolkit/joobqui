module JoobQUI::ControlPlane
  struct DurabilityReport
    include JSON::Serializable
    getter level : String
    getter reasons : Array(String)
    getter observed_at : Time
    getter connected : Bool = true
    getter used_memory_bytes : Int64?
    getter maxmemory_bytes : Int64?
    getter maxmemory_policy : String?

    def initialize(@level, @reasons, @observed_at = Time.utc, @used_memory_bytes = nil, @maxmemory_bytes = nil, @maxmemory_policy = nil); end
  end

  module DurabilityAssessment
    def self.assess(persistence : Hash(String, String), memory : Hash(String, String), fsync : String?, snapshots : String?) : DurabilityReport
      policy = memory["maxmemory_policy"]?
      level, reasons = classify(persistence, policy, fsync, snapshots)
      DurabilityReport.new(level, reasons, used_memory_bytes: memory["used_memory"]?.try(&.to_i64?), maxmemory_bytes: memory["maxmemory"]?.try(&.to_i64?), maxmemory_policy: policy && %w[noeviction allkeys-lru volatile-lru allkeys-random volatile-random volatile-ttl allkeys-lfu volatile-lfu].includes?(policy) ? policy : nil)
    end

    private def self.classify(p, policy, fsync, snapshots) : Tuple(String, Array(String))
      return {"None", ["eviction_enabled"]} if policy && policy != "noeviction"
      aof = p["aof_enabled"]?
      if aof == "1" && (p["aof_last_write_status"]? == "err" || p["aof_last_bgrewrite_status"]? == "err")
        return {"None", ["aof_unhealthy"]}
      end
      return {"Unverified", ["memory_policy_unverified"]} unless policy == "noeviction"
      if aof == "1"
        return {"Unverified", ["aof_health_unverified"]} unless p["aof_last_write_status"]? == "ok" && p["aof_last_bgrewrite_status"]? == "ok"
        case fsync
        when "always"         then {"Durable", ["noeviction", "healthy_aof", "appendfsync_always"]}
        when "everysec", "no" then {"Weak", ["noeviction", "healthy_aof", "weaker_aof_fsync"]}
        else                       {"Unverified", ["appendfsync_unverified"]}
        end
      elsif aof == "0"
        return {"Unverified", ["snapshot_configuration_unverified"]} if snapshots.nil?
        return {"None", ["persistence_disabled"]} if snapshots.empty?
        parts = snapshots.split
        return {"Unverified", ["snapshot_configuration_unverified"]} unless parts.size.even? && parts.size <= 32 && parts.each_slice(2).all? { |pair| (pair[0].to_i64? || 0) > 0 && (pair[1].to_i64? || -1) >= 0 }
        return {"None", ["rdb_unhealthy"]} if p["rdb_last_bgsave_status"]? == "err"
        return {"Unverified", ["rdb_health_unverified"]} unless p["rdb_last_bgsave_status"]? == "ok" && (p["rdb_last_save_time"]?.try(&.to_i64?) || 0) > 0
        {"Weak", ["noeviction", "healthy_configured_rdb"]}
      else
        {"Unverified", ["persistence_unverified"]}
      end
    end
  end
end
