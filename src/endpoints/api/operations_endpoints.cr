module JoobQUI::Api::Endpoints::OperationsEndpoints
  struct InternalTelemetryEndpoint
    include Azu::Endpoint(NoInput, Json(Hash(String, Int64)))

    def call : Json(Hash(String, Int64))
      redis = JoobQ::RedisStore.instance.redis
      values = {
        "processed_total" => redis.hget("joobq:stats:total_processed", "global").try(&.to_i64) || 0_i64,
        "completed_total" => redis.hget("joobq:stats:total_completed", "global").try(&.to_i64) || 0_i64,
        "retries_total"   => redis.hget("joobq:stats:total_retries", "global").try(&.to_i64) || 0_i64,
        "delayed"         => redis.zcard("joobq:delayed_jobs").to_i64,
        "dead"            => redis.zcard("joobq:dead_letter").to_i64,
      }
      Json.new(values)
    end
  end

  struct LicenseEndpoint
    include Azu::Endpoint(NoInput, Json(NamedTuple(shared_login: Bool, configured: Bool)))

    def call : Json(NamedTuple(shared_login: Bool, configured: Bool))
      Json.new({shared_login: true, configured: true})
    end
  end
end
