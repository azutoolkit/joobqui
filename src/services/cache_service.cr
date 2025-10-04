module JoobQUI
  # Cache service for job data caching
  # Provides in-memory caching to reduce Redis load
  class CacheService
    TTL = 60 # Default TTL in seconds

    @redis_store : JoobQ::RedisStore

    def initialize(@redis_store : JoobQ::RedisStore = JoobQ.store.as(JoobQ::RedisStore))
    end

    # Cache job info with TTL
    def cache_job_info(jid : String, job_info : Hash(String, JSON::Any), ttl : Int32 = TTL) : Nil
      cache_key = "joobqui:cache:job:#{jid}"
      cache_data = job_info.merge({"cached_at" => JSON::Any.new(Time.utc.to_unix)}).to_json
      @redis_store.redis.setex(cache_key, ttl, cache_data)
    rescue ex
      Log.warn { "Failed to cache job info for #{jid}: #{ex.message}" }
    end

    # Get cached job info
    def get_cached_job_info(jid : String) : Hash(String, JSON::Any)?
      cache_key = "joobqui:cache:job:#{jid}"
      cached_data = @redis_store.redis.get(cache_key)
      return nil unless cached_data

      parsed = JSON.parse(cached_data.to_s)
      parsed.as_h.transform_values { |v| v.as(JSON::Any) }
    rescue
      nil
    end

    # Batch get cached job info
    def get_cached_job_info_batch(jids : Array(String)) : Hash(String, Hash(String, JSON::Any))
      results = {} of String => Hash(String, JSON::Any)
      return results if jids.empty?

      cache_keys = jids.map { |jid| "joobqui:cache:job:#{jid}" }

      # Use pipeline for batch operations
      cached_values = @redis_store.redis.pipelined do |pipe|
        cache_keys.each { |key| pipe.get(key) }
      end

      jids.each_with_index do |jid, index|
        cached_data = cached_values[index]?
        next unless cached_data && !cached_data.to_s.empty?

        begin
          parsed = JSON.parse(cached_data.to_s)
          results[jid] = parsed.as_h.transform_values { |v| v.as(JSON::Any) }
        rescue
          # Skip invalid cache entries
        end
      end

      results
    rescue ex
      Log.warn { "Failed to batch get cached job info: #{ex.message}" }
      {} of String => Hash(String, JSON::Any)
    end

    # Batch cache job info
    def cache_job_info_batch(jobs_data : Hash(String, Hash(String, JSON::Any)), ttl : Int32 = TTL) : Nil
      return if jobs_data.empty?

      @redis_store.redis.pipelined do |pipe|
        jobs_data.each do |jid, job_data|
          cache_key = "joobqui:cache:job:#{jid}"
          cache_data = job_data.merge({"cached_at" => JSON::Any.new(Time.utc.to_unix)}).to_json
          pipe.setex(cache_key, ttl, cache_data)
        end
      end
    rescue ex
      Log.warn { "Failed to batch cache job info: #{ex.message}" }
    end

    # Invalidate job cache
    def invalidate_job_cache(jid : String) : Nil
      cache_key = "joobqui:cache:job:#{jid}"
      @redis_store.redis.del(cache_key)
    rescue ex
      Log.warn { "Failed to invalidate job cache for #{jid}: #{ex.message}" }
    end

    # Cache job list
    def cache_job_list(cache_key : String, jobs : Array(Hash(String, JSON::Any)), ttl : Int32 = TTL) : Nil
      cache_data = jobs.to_json
      @redis_store.redis.setex("joobqui:cache:list:#{cache_key}", ttl, cache_data)
    rescue ex
      Log.warn { "Failed to cache job list #{cache_key}: #{ex.message}" }
    end

    # Get cached job list
    def get_cached_job_list(cache_key : String) : Array(Hash(String, JSON::Any))?
      cached_data = @redis_store.redis.get("joobqui:cache:list:#{cache_key}")
      return nil unless cached_data

      parsed = JSON.parse(cached_data.to_s)
      parsed.as_a.map do |item|
        item.as_h.transform_values { |v| v.as(JSON::Any) }
      end
    rescue
      nil
    end

    # Invalidate job list cache
    def invalidate_job_list_cache(cache_key : String) : Nil
      @redis_store.redis.del("joobqui:cache:list:#{cache_key}")
    rescue ex
      Log.warn { "Failed to invalidate job list cache #{cache_key}: #{ex.message}" }
    end

    # Cache job error details
    def cache_job_error_details(cache_key : String, error_data : Hash(String, JSON::Any), ttl : Int32 = 300) : Nil
      cache_data = error_data.to_json
      @redis_store.redis.setex("joobqui:cache:error:#{cache_key}", ttl, cache_data)
    rescue ex
      Log.warn { "Failed to cache job error details #{cache_key}: #{ex.message}" }
    end

    # Get cached job error details
    def get_cached_job_error_details(cache_key : String) : Hash(String, JSON::Any)?
      cached_data = @redis_store.redis.get("joobqui:cache:error:#{cache_key}")
      return nil unless cached_data

      parsed = JSON.parse(cached_data.to_s)
      parsed.as_h.transform_values { |v| v.as(JSON::Any) }
    rescue
      nil
    end

    # Invalidate job error details cache
    def invalidate_job_error_details_cache(cache_key : String) : Nil
      @redis_store.redis.del("joobqui:cache:error:#{cache_key}")
    rescue ex
      Log.warn { "Failed to invalidate job error details cache #{cache_key}: #{ex.message}" }
    end

    # Clear all caches
    def clear_all : Nil
      # Delete all cache keys matching our pattern
      cursor = "0"
      loop do
        result = @redis_store.redis.scan(cursor, match: "joobqui:cache:*", count: 100)
        cursor = result[0].as(String)
        keys = result[1].as(Array)

        keys.each do |key|
          @redis_store.redis.del(key.to_s)
        end

        break if cursor == "0"
      end
    rescue ex
      Log.warn { "Failed to clear all caches: #{ex.message}" }
    end
  end
end
