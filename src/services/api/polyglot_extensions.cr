module JoobQ
  # Extends WorkerInfo with optional polyglot SDK telemetry fields while preserving full backward
  # compatibility with Crystal workers and existing Redis entries.
  struct WorkerInfo
    getter sdk_language : String = "crystal"
    getter sdk_version : String? = nil
    getter service_name : String? = nil
    getter team : String? = nil
    getter active_leases : Int32 = 0
    getter poll_latency_ms : Float64? = nil
    getter delivery_mode : String = "poll"

    def initialize(@id, @host, @pid, @version, @started_at, @status, @queues,
                   @concurrency, @fibers_active, @rss_kb, @cpu_pct, @last_heartbeat,
                   @sdk_language = "crystal", @sdk_version = nil, @service_name = nil,
                   @active_leases = 0, @poll_latency_ms = nil, @delivery_mode = "poll",
                   @team = nil)
    end
  end
end

module JoobQUI::Api::Views
  @[JSON::Serializable::Options(emit_nulls: true)]
  record PolyglotFrame, file : String, line : Int32, function : String do
    include JSON::Serializable

    def self.from_www_form(value : String) : self
      from_json(value)
    end
  end
end
