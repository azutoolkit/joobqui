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
      handler.try(&.remove_job(jid)) || false
    end

    # Get jobs from a specific state with pagination support
    def find_all_by_state(state : String, page : Int32 = 1, per_page : Int32 = 100) : Array(String)
      offset = (page - 1) * per_page

      case state
      when "processing"
        @redis_store.processing_list_paginated(offset, per_page)
      when "delayed"
        @redis_store.list_sorted_set_jobs("joobq:delayed_jobs", page, per_page)
      when "retrying"
        # Use optimized Redis query for retrying jobs
        @redis_store.get_retrying_jobs_paginated(page, per_page)
      when "failed"
        @redis_store.list_sorted_set_jobs("joobq:failed_jobs", page, per_page)
      when "dead"
        @redis_store.list_sorted_set_jobs("joobq:dead_letter", page, per_page)
      when "queued"
        # Get jobs from all queues with pagination
        get_queued_jobs_paginated(page, per_page)
      else
        [] of String
      end
    end

    # Get queued jobs from all queues with pagination
    private def get_queued_jobs_paginated(page : Int32, per_page : Int32) : Array(String)
      jobs = [] of String
      queue_names = JoobQ.queues.keys

      # Calculate how many jobs to get from each queue
      jobs_per_queue = (per_page.to_f / queue_names.size).ceil.to_i

      queue_names.each do |queue_name|
        break if jobs.size >= per_page
        remaining = per_page - jobs.size
        queue_jobs = @redis_store.list_jobs(queue_name, page, [remaining, jobs_per_queue].min)
        jobs.concat(queue_jobs)
      end

      jobs.first(per_page)
    end

    # Get job count for a specific state - optimized with Redis operations
    def count_by_state(state : String) : Int32
      case state
      when "processing"
        @redis_store.get_processing_jobs_count
      when "delayed"
        @redis_store.redis.zcard("joobq:delayed_jobs").to_i
      when "retrying"
        @redis_store.get_retrying_jobs_count
      when "failed"
        @redis_store.redis.zcard("joobq:failed_jobs").to_i
      when "dead"
        @redis_store.redis.zcard("joobq:dead_letter").to_i
      when "queued"
        get_queued_jobs_count
      else
        0
      end
    rescue
      0
    end

    # Get total count of queued jobs across all queues using pipelining
    private def get_queued_jobs_count : Int32
      queue_names = JoobQ.queues.keys
      return 0 if queue_names.empty?

      results = @redis_store.redis.pipelined do |pipe|
        queue_names.each do |queue_name|
          pipe.llen(queue_name)
        end
      end

      results.sum { |result| result.as(Int64).to_i }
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

    # Batch lookup for multiple jobs across states - optimized with pipelining
    def find_jobs_batch(jids : Array(String)) : Hash(String, {String?, String?})
      results = {} of String => {String?, String?}

      # Initialize all results as not found
      jids.each { |jid| results[jid] = {nil, nil} }

      # Use pipelining to check all JIDs across all states efficiently
      @handlers.each do |handler|
        handler.find_jobs_batch(jids).each do |jid, job_data|
          if job_data && results[jid][0].nil? # Only set if not already found
            results[jid] = {job_data, handler.state_name}
          end
        end
      end

      results
    end

    # Get job statistics for all states using pipelining
    def get_all_state_counts : Hash(String, Int32)
      results = @redis_store.redis.pipelined do |pipe|
        # Processing jobs count
        pipe.llen("joobq:processing")
        # Delayed jobs count
        pipe.zcard("joobq:delayed_jobs")
        # Failed jobs count
        pipe.zcard("joobq:failed_jobs")
        # Dead jobs count
        pipe.zcard("joobq:dead_letter")
        # Queued jobs count (sum of all queues)
        JoobQ.queues.each do |queue_name, _|
          pipe.llen(queue_name)
        end
      end

      queued_total = JoobQ.queues.keys.map_with_index { |_, i| results[4 + i].as(Int64).to_i }.sum
      retrying_count = @redis_store.get_retrying_jobs_count

      {
        "processing" => results[0].as(Int64).to_i,
        "delayed"    => results[1].as(Int64).to_i,
        "retrying"   => retrying_count,
        "failed"     => results[2].as(Int64).to_i,
        "dead"       => results[3].as(Int64).to_i,
        "queued"     => queued_total,
      }
    rescue ex
      Log.error &.emit("Error getting state counts", error: ex.message)
      {
        "processing" => 0,
        "delayed"    => 0,
        "retrying"   => 0,
        "failed"     => 0,
        "dead"       => 0,
        "queued"     => 0,
      }
    end
  end
end
