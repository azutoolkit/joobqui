require "./redis_store"
require "json"
require "time"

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

  abstract class EnvironmentProbe
    abstract def call(endpoint : RedisEndpoint) : DurabilityReport
  end

  class RedisHealthProbe < EnvironmentProbe
    @slots : ::Channel(Nil)

    def initialize(@connections : ProbeConnections, @telemetry : RedisTelemetry = RedisTelemetry.new, concurrency : Int32 = 8, @deadline : Time::Span = 15.seconds)
      raise ArgumentError.new("Probe concurrency must be 1..8") unless (1..8).includes?(concurrency)
      raise ArgumentError.new("Probe deadline must be positive and at most 15 seconds") unless @deadline > Time::Span.zero && @deadline <= 15.seconds
      @slots = ::Channel(Nil).new(concurrency)
      concurrency.times { @slots.send(nil) }
    end

    def call(endpoint : RedisEndpoint) : DurabilityReport
      select
      when @slots.receive
      else
        @telemetry.pressure
        raise ApiFailure.new(503, "probe_capacity_exhausted")
      end
      finished = ::Channel(Nil).new(1)
      connection : RedisConnection? = nil
      timed_out = false
      spawn do
        select
        when finished.receive
        when timeout(@deadline)
          timed_out = true
          connection.try(&.close)
        end
      end
      report : DurabilityReport? = nil
      begin
        @connections.with_connection(endpoint) do |conn|
          connection = conn
          raise ApiFailure.new(503, "probe_deadline_exceeded") if timed_out
          persistence = info(conn, "persistence")
          memory = info(conn, "memory")
          fsync = setting(conn, "appendfsync")
          snapshots = setting(conn, "save")
          raise ApiFailure.new(503, "probe_deadline_exceeded") if timed_out
          report = DurabilityAssessment.assess(persistence, memory, fsync, snapshots)
        end
        result = report.not_nil!
        @telemetry.probe(result.level)
        result
      rescue
        @telemetry.probe(nil)
        raise ApiFailure.new(503, timed_out ? "probe_deadline_exceeded" : "redis_probe_unavailable")
      ensure
        finished.send(nil)
        @slots.send(nil)
      end
    end

    private def info(conn : RedisConnection, section : String) : Hash(String, String)
      raw = conn.command(["INFO", section]) || return {} of String => String
      fields = {} of String => String
      raw.each_line.each_with_index do |line, i|
        raise ApiFailure.new(503, "redis_reply_unavailable") if i >= 2048
        key, separator, value = line.strip.partition(':')
        next if separator.empty? || key.starts_with?('#')
        if %w[aof_enabled aof_last_write_status aof_last_bgrewrite_status rdb_last_bgsave_status rdb_last_save_time maxmemory_policy used_memory maxmemory].includes?(key)
          raise ApiFailure.new(503, "redis_reply_unavailable") if fields.has_key?(key)
          fields[key] = value
        end
      end
      fields
    rescue RedisCommandRefused
      {} of String => String
    end

    private def setting(conn : RedisConnection, key : String) : String?
      values = conn.values(["CONFIG", "GET", key])
      values && values.size == 2 && values[0] == key ? values[1] : nil
    rescue RedisCommandRefused
      nil
    end
  end
end
