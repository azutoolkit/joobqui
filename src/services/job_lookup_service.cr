module JoobQUI
  # Service for finding job data by job ID (jid) from Redis store
  class JobLookupService
    def initialize(@store : JoobQ::RedisStore = JoobQ.store.as(JoobQ::RedisStore))
    end

    # Find job data by job ID (jid) across all possible Redis locations
    # Returns the job data as JSON string if found, nil otherwise
    def find_job_by_jid(jid : String) : String?
      # Search in all possible locations where jobs can be stored

      # 1. Check in active queues
      if job_data = find_in_queues(jid)
        return job_data
      end

      # 2. Check in processing queues
      if job_data = find_in_processing_queues(jid)
        return job_data
      end

      # 3. Check in delayed jobs
      if job_data = find_in_delayed_jobs(jid)
        return job_data
      end

      # 4. Check in failed jobs
      if job_data = find_in_failed_jobs(jid)
        return job_data
      end

      # 5. Check in dead letter queue
      if job_data = find_in_dead_letter(jid)
        return job_data
      end

      # 6. Check in worker claims (jobs currently being processed)
      if job_data = find_in_worker_claims(jid)
        return job_data
      end

      nil
    end

    # Parse job data and return structured information
    def get_job_info(jid : String) : Hash(String, JSON::Any)?
      if job_data = find_job_by_jid(jid)
        begin
          parsed = JSON.parse(job_data)
          return {
            "jid"      => JSON::Any.new(parsed["jid"]?.try(&.as_s) || jid),
            "queue"    => JSON::Any.new(parsed["queue"]?.try(&.as_s) || "unknown"),
            "status"   => JSON::Any.new(parsed["status"]?.try(&.as_s) || "unknown"),
            "retries"  => JSON::Any.new(parsed["retries"]?.try(&.as_i64) || 0_i64),
            "expires"  => JSON::Any.new(parsed["expires"]?.try(&.as_i64) || 0_i64),
            "error"    => parsed["error"]? || JSON::Any.new(nil),
            "raw_data" => JSON::Any.new(job_data),
          }
        rescue JSON::Error
          return {
            "jid"      => JSON::Any.new(jid),
            "queue"    => JSON::Any.new("unknown"),
            "status"   => JSON::Any.new("corrupted"),
            "error"    => JSON::Any.new("Invalid JSON data"),
            "raw_data" => JSON::Any.new(job_data),
          }
        end
      end
      nil
    end

    private def find_in_queues(jid : String) : String?
      JoobQ.queues.each do |queue_name, _|
        if job_data = search_list_for_jid(queue_name, jid)
          return job_data
        end
      end
      nil
    end

    private def find_in_processing_queues(jid : String) : String?
      JoobQ.queues.each do |queue_name, _|
        processing_queue = "joobq:processing:#{queue_name}"
        if job_data = search_list_for_jid(processing_queue, jid)
          return job_data
        end
      end
      nil
    end

    private def find_in_delayed_jobs(jid : String) : String?
      search_sorted_set_for_jid("joobq:delayed_jobs", jid)
    end

    private def find_in_failed_jobs(jid : String) : String?
      search_sorted_set_for_jid("joobq:failed_jobs", jid)
    end

    private def find_in_dead_letter(jid : String) : String?
      search_sorted_set_for_jid("joobq:dead_letter", jid)
    end

    private def find_in_worker_claims(jid : String) : String?
      # Search through worker claim keys
      # Pattern: joobq:processing:queue_name:worker_id:job_number
      keys = @store.redis.keys("joobq:processing:*:*")

      keys.each do |key|
        begin
          # Check if this is a worker claim key
          if key.to_s.count(':') >= 4
            job_data = @store.redis.hget(key.to_s, "job")
            if job_data && contains_jid?(job_data.to_s, jid)
              return job_data.to_s
            end
          end
        rescue
          # Continue searching if this key fails
          next
        end
      end
      nil
    end

    # Search in Redis list for job with specific jid
    private def search_list_for_jid(list_key : String, jid : String) : String?
      begin
        # Get all jobs from the list (this could be optimized for large lists)
        jobs = @store.redis.lrange(list_key, 0, -1)

        jobs.each do |job_data|
          if contains_jid?(job_data.to_s, jid)
            return job_data.to_s
          end
        end
      rescue
        # Continue if this list doesn't exist or fails
      end
      nil
    end

    # Search in Redis sorted set for job with specific jid
    private def search_sorted_set_for_jid(set_key : String, jid : String) : String?
      begin
        # Get all jobs from the sorted set
        jobs = @store.redis.zrange(set_key, 0, -1)

        jobs.each do |job_data|
          if contains_jid?(job_data.to_s, jid)
            return job_data.to_s
          end
        end
      rescue
        # Continue if this set doesn't exist or fails
      end
      nil
    end

    # Check if job data contains the specified jid
    private def contains_jid?(job_data : String, jid : String) : Bool
      begin
        parsed = JSON.parse(job_data)
        job_jid = parsed["jid"]?.try(&.as_s)
        return job_jid == jid
      rescue JSON::Error
        # If we can't parse JSON, do a simple string search as fallback
        return job_data.includes?(jid)
      end
    end
  end
end
