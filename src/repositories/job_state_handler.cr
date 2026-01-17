module JoobQUI
  # Strategy Pattern: Abstract handler for job state operations
  # Each job state (Processing, Delayed, Retrying, Dead) implements this interface
  abstract class JobStateHandler
    def initialize(@redis_store : JoobQ::RedisStore)
    end

    # Template Method Pattern: Find job in the specific state location
    abstract def find_job(jid : String) : String?

    # Template Method Pattern: Remove job from the specific state location
    abstract def remove_job(jid : String) : Bool

    # Template Method Pattern: Find multiple jobs by JIDs
    abstract def find_jobs_batch(jids : Array(String)) : Hash(String, String?)

    # Get the Redis key(s) for this job state
    abstract def redis_keys : Array(String)

    # Get the state name for logging/messaging
    abstract def state_name : String

    # Common method to validate job exists in this state
    def job_exists?(jid : String) : Bool
      find_job(jid) != nil
    end

    # Common method to extract JID from job data
    protected def extract_jid(job_data : String) : String?
      parsed = JSON.parse(job_data)
      parsed["jid"]?.try(&.as_s)
    rescue JSON::Error
      nil
    end

    # Common method to check if job data contains JID
    protected def contains_jid?(job_data : String, jid : String) : Bool
      extract_jid(job_data) == jid
    end

    # Common method to search in Redis list
    protected def search_list(list_key : String, jid : String) : String?
      jobs = @redis_store.redis.lrange(list_key, 0, -1)
      found = jobs.find { |job_data| contains_jid?(job_data.to_s, jid) }
      found ? found.to_s : nil
    rescue
      nil
    end

    # Common method to search in Redis sorted set
    protected def search_sorted_set(set_key : String, jid : String) : String?
      jobs = @redis_store.redis.zrange(set_key, 0, -1)
      found = jobs.find { |job_data| contains_jid?(job_data.to_s, jid) }
      found ? found.to_s : nil
    rescue
      nil
    end

    # Common method to remove from Redis list
    protected def remove_from_list(list_key : String, job_data : String) : Bool
      @redis_store.redis.lrem(list_key, 1, job_data) > 0
    rescue
      false
    end

    # Common method to remove from Redis sorted set
    protected def remove_from_sorted_set(set_key : String, job_data : String) : Bool
      @redis_store.redis.zrem(set_key, job_data) > 0
    rescue
      false
    end

    # Common method to batch search in Redis list
    # Optimized: O(n) instead of O(n*m) by pre-indexing JIDs in a Set
    protected def search_list_batch(list_key : String, jids : Array(String)) : Hash(String, String?)
      results = {} of String => String?
      jids.each { |jid| results[jid] = nil }

      # Pre-index JIDs for O(1) lookup
      jid_set = jids.to_set
      found_count = 0
      target_count = jids.size

      jobs = @redis_store.redis.lrange(list_key, 0, -1)
      jobs.each do |job_data|
        break if found_count >= target_count  # Early exit when all found

        job_str = job_data.to_s
        extracted_jid = extract_jid(job_str)
        if extracted_jid && jid_set.includes?(extracted_jid) && results[extracted_jid].nil?
          results[extracted_jid] = job_str
          found_count += 1
        end
      end

      results
    rescue
      results
    end

    # Common method to batch search in Redis sorted set
    # Optimized: O(n) instead of O(n*m) by pre-indexing JIDs in a Set
    protected def search_sorted_set_batch(set_key : String, jids : Array(String)) : Hash(String, String?)
      results = {} of String => String?
      jids.each { |jid| results[jid] = nil }

      # Pre-index JIDs for O(1) lookup
      jid_set = jids.to_set
      found_count = 0
      target_count = jids.size

      jobs = @redis_store.redis.zrange(set_key, 0, -1)
      jobs.each do |job_data|
        break if found_count >= target_count  # Early exit when all found

        job_str = job_data.to_s
        extracted_jid = extract_jid(job_str)
        if extracted_jid && jid_set.includes?(extracted_jid) && results[extracted_jid].nil?
          results[extracted_jid] = job_str
          found_count += 1
        end
      end

      results
    rescue
      results
    end
  end

  # Handler for jobs in Processing state
  class ProcessingStateHandler < JobStateHandler
    def find_job(jid : String) : String?
      processing_jobs = @redis_store.processing_list
      processing_jobs.find { |job_data| contains_jid?(job_data, jid) }
    end

    # Optimized: O(n) instead of O(n*m) by pre-indexing JIDs in a Set
    def find_jobs_batch(jids : Array(String)) : Hash(String, String?)
      results = {} of String => String?
      jids.each { |jid| results[jid] = nil }

      # Pre-index JIDs for O(1) lookup
      jid_set = jids.to_set
      found_count = 0
      target_count = jids.size

      processing_jobs = @redis_store.processing_list
      processing_jobs.each do |job_data|
        break if found_count >= target_count  # Early exit when all found

        extracted_jid = extract_jid(job_data)
        if extracted_jid && jid_set.includes?(extracted_jid) && results[extracted_jid].nil?
          results[extracted_jid] = job_data
          found_count += 1
        end
      end

      results
    end

    def remove_job(jid : String) : Bool
      job_data = find_job(jid)
      return false unless job_data

      # Remove from all processing queues
      JoobQ.queues.each do |queue_name, _|
        processing_queue = "joobq:processing:#{queue_name}"
        if remove_from_list(processing_queue, job_data)
          return true
        end
      end
      false
    end

    def redis_keys : Array(String)
      JoobQ.queues.keys.map { |name| "joobq:processing:#{name}" }
    end

    def state_name : String
      "processing"
    end
  end

  # Handler for jobs in Delayed state
  class DelayedStateHandler < JobStateHandler
    def find_job(jid : String) : String?
      search_sorted_set("joobq:delayed_jobs", jid)
    end

    def find_jobs_batch(jids : Array(String)) : Hash(String, String?)
      search_sorted_set_batch("joobq:delayed_jobs", jids)
    end

    def remove_job(jid : String) : Bool
      job_data = find_job(jid)
      return false unless job_data
      remove_from_sorted_set("joobq:delayed_jobs", job_data)
    end

    def redis_keys : Array(String)
      ["joobq:delayed_jobs"]
    end

    def state_name : String
      "delayed"
    end
  end

  # Handler for jobs in Retrying state (subset of delayed with Retrying status)
  class RetryingStateHandler < DelayedStateHandler
    def find_job(jid : String) : String?
      # First find in delayed, then verify it's a retry
      job_data = super
      return nil unless job_data

      begin
        parsed = JSON.parse(job_data)
        status = parsed["status"]?.try(&.as_s)
        return job_data if status == "Retrying"
      rescue
      end
      nil
    end

    def find_jobs_batch(jids : Array(String)) : Hash(String, String?)
      results = super # Get all delayed jobs

      # Filter to only include jobs with "Retrying" status
      filtered_results = {} of String => String?
      results.each do |jid, job_data|
        if job_data
          begin
            parsed = JSON.parse(job_data)
            status = parsed["status"]?.try(&.as_s)
            filtered_results[jid] = job_data if status == "Retrying"
          rescue
          end
        end
      end

      filtered_results
    end

    def state_name : String
      "retrying"
    end
  end

  # Handler for jobs in Failed state
  class FailedStateHandler < JobStateHandler
    def find_job(jid : String) : String?
      search_sorted_set("joobq:failed_jobs", jid)
    end

    def find_jobs_batch(jids : Array(String)) : Hash(String, String?)
      search_sorted_set_batch("joobq:failed_jobs", jids)
    end

    def remove_job(jid : String) : Bool
      job_data = find_job(jid)
      return false unless job_data
      remove_from_sorted_set("joobq:failed_jobs", job_data)
    end

    def redis_keys : Array(String)
      ["joobq:failed_jobs"]
    end

    def state_name : String
      "failed"
    end
  end

  # Handler for jobs in Dead state
  class DeadStateHandler < JobStateHandler
    def find_job(jid : String) : String?
      search_sorted_set("joobq:dead_letter", jid)
    end

    def find_jobs_batch(jids : Array(String)) : Hash(String, String?)
      search_sorted_set_batch("joobq:dead_letter", jids)
    end

    def remove_job(jid : String) : Bool
      job_data = find_job(jid)
      return false unless job_data
      remove_from_sorted_set("joobq:dead_letter", job_data)
    end

    def redis_keys : Array(String)
      ["joobq:dead_letter"]
    end

    def state_name : String
      "dead"
    end
  end

  # Handler for jobs in Queued state
  class QueuedStateHandler < JobStateHandler
    def find_job(jid : String) : String?
      JoobQ.queues.each do |queue_name, _|
        if job_data = search_list(queue_name, jid)
          return job_data
        end
      end
      nil
    end

    def find_jobs_batch(jids : Array(String)) : Hash(String, String?)
      results = {} of String => String?
      jids.each { |jid| results[jid] = nil }

      JoobQ.queues.each do |queue_name, _|
        queue_results = search_list_batch(queue_name, jids)
        queue_results.each do |jid, job_data|
          if job_data && results[jid].nil?
            results[jid] = job_data
          end
        end
      end

      results
    end

    def remove_job(jid : String) : Bool
      job_data = find_job(jid)
      return false unless job_data

      # Find and remove from the correct queue
      JoobQ.queues.each do |queue_name, _|
        if remove_from_list(queue_name, job_data)
          return true
        end
      end
      false
    end

    def redis_keys : Array(String)
      JoobQ.queues.keys
    end

    def state_name : String
      "queued"
    end
  end
end
