module JoobQUI
  # Repository Pattern: Centralized data access for jobs
  # Provides a single interface for job data retrieval across all states
  class JobRepository
    @handlers : Array(JobStateHandler)

    def initialize(@redis_store : JoobQ::RedisStore = JoobQ.store.as(JoobQ::RedisStore))
      @handlers = init_handlers
    end

    # Find job by JID across all states
    def find_by_jid(jid : String) : {String?, String?}
      @handlers.each do |handler|
        if job_data = handler.find_job(jid)
          return {job_data, handler.state_name}
        end
      end
      {nil, nil}
    end

    # Find job in a specific state
    def find_by_jid_and_state(jid : String, state : String) : String?
      handler = get_handler(state)
      handler?.try(&.find_job(jid))
    end

    # Remove job from a specific state
    def remove_from_state(jid : String, state : String) : Bool
      handler = get_handler(state)
      handler?.try(&.remove_job(jid)) || false
    end

    # Get all jobs from a specific state
    def find_all_by_state(state : String, limit : Int32 = 1000) : Array(String)
      case state
      when "processing"
        @redis_store.processing_list
      when "delayed", "retrying"
        jobs = @redis_store.list_sorted_set_jobs("joobq:delayed_jobs", 1, limit)
        return jobs if state == "delayed"
        # Filter for retrying jobs only
        jobs.select do |job_json|
          begin
            parsed = JSON.parse(job_json)
            parsed["status"]?.try(&.as_s) == "Retrying"
          rescue
            false
          end
        end
      when "failed"
        @redis_store.list_sorted_set_jobs("joobq:failed_jobs", 1, limit)
      when "dead"
        @redis_store.list_sorted_set_jobs("joobq:dead_letter", 1, limit)
      when "queued"
        jobs = [] of String
        JoobQ.queues.each do |queue_name, _|
          queue_jobs = @redis_store.list_jobs(queue_name)
          jobs.concat(queue_jobs)
        end
        jobs
      else
        [] of String
      end
    end

    # Get job count for a specific state
    def count_by_state(state : String) : Int32
      case state
      when "processing"
        @redis_store.redis.llen("joobq:processing").to_i
      when "delayed"
        @redis_store.redis.zcard("joobq:delayed_jobs").to_i
      when "retrying"
        find_all_by_state("retrying", 10000).size
      when "failed"
        @redis_store.redis.zcard("joobq:failed_jobs").to_i
      when "dead"
        @redis_store.redis.zcard("joobq:dead_letter").to_i
      when "queued"
        total = 0
        JoobQ.queues.each do |queue_name, _|
          total += @redis_store.redis.llen(queue_name).to_i
        end
        total
      else
        0
      end
    rescue
      0
    end

    # Parse job data to structured format
    def parse_job_data(job_data : String, status_hint : String = "unknown") : Hash(String, JSON::Any)?
      return nil if job_data.empty?

      begin
        parsed = JSON.parse(job_data)
        {
          "jid"        => JSON::Any.new(parsed["jid"]?.try(&.as_s) || "unknown"),
          "queue"      => JSON::Any.new(parsed["queue"]?.try(&.as_s) || "unknown"),
          "status"     => JSON::Any.new(parsed["status"]?.try(&.as_s) || status_hint),
          "retries"    => JSON::Any.new(parsed["retries"]?.try(&.as_i64) || 0_i64),
          "expires"    => JSON::Any.new(parsed["expires"]?.try(&.as_i64) || 0_i64),
          "created_at" => JSON::Any.new(parsed["created_at"]?.try(&.as_i64) || 0_i64),
          "error"      => parsed["error"]? || JSON::Any.new(nil),
          "raw_data"   => JSON::Any.new(job_data),
        }
      rescue JSON::Error
        {
          "jid"      => JSON::Any.new("unknown"),
          "queue"    => JSON::Any.new("unknown"),
          "status"   => JSON::Any.new("corrupted"),
          "error"    => JSON::Any.new("Invalid JSON data"),
          "raw_data" => JSON::Any.new(job_data),
        }
      end
    end

    # Extract JID from job data
    def extract_jid(job_data : String) : String?
      parsed = JSON.parse(job_data)
      parsed["jid"]?.try(&.as_s)
    rescue JSON::Error
      nil
    end

    # Extract queue name from job data
    def extract_queue_name(job_data : String) : String?
      parsed = JSON.parse(job_data)
      parsed["queue"]?.try(&.as_s)
    rescue JSON::Error
      nil
    end

    private def init_handlers : Array(JobStateHandler)
      [
        ProcessingStateHandler.new(@redis_store),
        DelayedStateHandler.new(@redis_store),
        RetryingStateHandler.new(@redis_store),
        FailedStateHandler.new(@redis_store),
        DeadStateHandler.new(@redis_store),
        QueuedStateHandler.new(@redis_store),
      ]
    end

    private def get_handler(state : String) : JobStateHandler?
      @handlers.find { |h| h.state_name == state.downcase }
    end
  end
end

