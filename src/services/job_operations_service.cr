module JoobQUI
  # Unified service for job operations across all states
  # Consolidates ProcessingService, DelayedService, RetriesService, and DeadJobService
  # Uses Strategy Pattern via JobRepository and dependency injection
  class JobOperationsService < BaseService
    # Maximum number of jobs that can be processed in a single batch operation
    MAX_BATCH_SIZE = 1000

    def initialize(
      @repository : JobRepository = JobRepository.new,
      @cache_service : CacheService = CacheService.new,
    )
    end

    # Retry a job from any state (auto-detects state)
    def retry_job(jid : String, from_state : String? = nil) : Hash(String, String | Bool)
      execute_operation("retry_job") do
        # Find job and determine its current state
        job_data, detected_state = @repository.find_by_jid(jid)
        return failure_response("Job not found") unless job_data
        return failure_response("Could not determine job state") unless detected_state

        # Use provided state or auto-detected
        state = from_state || detected_state

        # Parse job data
        job_json = safe_json_parse(job_data)
        return failure_response("Invalid job data") unless job_json

        queue_name = extract_queue_name(job_data)
        return failure_response("Could not determine queue") unless queue_name

        # Validate queue exists
        if error = validate_queue(queue_name)
          return error
        end

        queue = find_queue(queue_name).not_nil!

        # Remove job from current state using repository
        unless @repository.remove_from_state(jid, state)
          return failure_response("Failed to remove job from #{state}")
        end

        # Reset job for retry
        reset_job_for_retry(job_json)

        # Add job back to queue using JoobQ API
        queue.retry(job_json.to_json)

        # Invalidate caches
        invalidate_job_caches(jid, state)

        success_response("Job #{jid} retried successfully from #{state}")
      end
    end

    # Delete a job from any state (auto-detects state)
    def delete_job(jid : String, from_state : String? = nil) : Hash(String, String | Bool)
      execute_operation("delete_job") do
        # Find job and determine its current state
        job_data, detected_state = @repository.find_by_jid(jid)
        return failure_response("Job not found") unless job_data
        return failure_response("Could not determine job state") unless detected_state

        # Use provided state or auto-detected
        state = from_state || detected_state

        # Parse job data for queue
        queue_name = extract_queue_name(job_data)
        return failure_response("Could not determine queue") unless queue_name

        # Validate queue exists
        if error = validate_queue(queue_name)
          return error
        end

        queue = find_queue(queue_name).not_nil!

        # Remove job from current state using repository
        unless @repository.remove_from_state(jid, state)
          return failure_response("Failed to remove job from #{state}")
        end

        # Use JoobQ Queue API to delete the job
        queue.delete_job(job_data)

        # Invalidate caches
        invalidate_job_caches(jid, state)

        success_response("Job #{jid} deleted successfully from #{state}")
      end
    end

    # Get detailed information about a job
    def get_job_details(jid : String) : Hash(String, JSON::Any)?
      # Try cache first
      if cached_info = @cache_service.get_cached_job_info(jid)
        return cached_info
      end

      # Fetch from repository
      job_data, state = @repository.find_by_jid(jid)
      return nil unless job_data

      # Parse and build job info
      job_info = @repository.parse_job_data(job_data, state || "unknown")

      # Cache the result
      if job_info
        @cache_service.cache_job_info(jid, job_info)
      end

      job_info
    end

    # Get jobs from a specific state with pagination
    def get_jobs_by_state(
      state : String,
      page : Int32 = 1,
      page_size : Int32 = 100,
    ) : Hash(String, JSON::Any)
      # Normalize pagination parameters
      page, page_size = normalize_pagination_params(page, page_size)

      cache_key = "#{state}_jobs_#{page}_#{page_size}"

      # Try cache first
      if cached_data = @cache_service.get_cached_job_list(cache_key)
        return build_state_jobs_response(cached_data, state, page, page_size)
      end

      # Fetch jobs from repository
      jobs_raw = @repository.find_all_by_state(state)

      if jobs_raw.empty?
        return build_empty_state_jobs_response(state, page, page_size)
      end

      # Apply pagination
      total_jobs = jobs_raw.size
      start_index, end_index = calculate_pagination_bounds(page, page_size, total_jobs)

      paginated_jobs = jobs_raw[start_index..end_index]

      # Process jobs
      processed_jobs = paginated_jobs.compact_map do |job_json|
        jid = @repository.extract_jid(job_json)
        next unless jid
        @repository.parse_job_data(job_json, state)
      end

      # Cache results
      @cache_service.cache_job_list(cache_key, processed_jobs, 60)

      build_state_jobs_response(processed_jobs, state, page, page_size, total_jobs)
    end

    # Batch retry multiple jobs
    def retry_jobs_batch(jids : Array(String)) : Hash(String, JSON::Any)
      # Enforce batch size limit to prevent resource exhaustion
      if jids.size > MAX_BATCH_SIZE
        return {
          "error"   => JSON::Any.new("Batch size exceeds maximum of #{MAX_BATCH_SIZE} jobs"),
          "success" => JSON::Any.new(false),
        }
      end

      results = [] of Hash(String, String | Bool)

      jids.each do |jid|
        result = retry_job(jid)
        results << result.merge({"jid" => jid})
      end

      {
        "results"    => JSON::Any.new(results.map { |r| JSON::Any.new(r.transform_values { |v| JSON::Any.new(v.to_s) }) }),
        "total"      => JSON::Any.new(jids.size.to_i64),
        "successful" => JSON::Any.new(results.count { |r| r["success"] == true }.to_i64),
        "failed"     => JSON::Any.new(results.count { |r| r["success"] == false }.to_i64),
      }
    end

    # Batch delete multiple jobs
    def delete_jobs_batch(jids : Array(String)) : Hash(String, JSON::Any)
      # Enforce batch size limit to prevent resource exhaustion
      if jids.size > MAX_BATCH_SIZE
        return {
          "error"   => JSON::Any.new("Batch size exceeds maximum of #{MAX_BATCH_SIZE} jobs"),
          "success" => JSON::Any.new(false),
        }
      end

      results = [] of Hash(String, String | Bool)

      jids.each do |jid|
        result = delete_job(jid)
        results << result.merge({"jid" => jid})
      end

      {
        "results"    => JSON::Any.new(results.map { |r| JSON::Any.new(r.transform_values { |v| JSON::Any.new(v.to_s) }) }),
        "total"      => JSON::Any.new(jids.size.to_i64),
        "successful" => JSON::Any.new(results.count { |r| r["success"] == true }.to_i64),
        "failed"     => JSON::Any.new(results.count { |r| r["success"] == false }.to_i64),
      }
    end

    # Get statistics for a specific state
    def get_state_statistics(state : String) : Hash(String, JSON::Any)
      count = @repository.count_by_state(state)

      {
        "state"           => JSON::Any.new(state),
        "job_count"       => JSON::Any.new(count.to_i64),
        "last_updated_at" => JSON::Any.new(Time.local.to_rfc3339),
      }
    end

    private def reset_job_for_retry(job_json : JSON::Any) : Nil
      job_hash = job_json.as_h
      job_hash["status"] = JSON::Any.new("enqueued")
      job_hash["retries"] = JSON::Any.new(0_i64)
      job_hash["error"] = JSON::Any.new(nil)
      job_hash["created_at"] = JSON::Any.new(Time.utc.to_unix)
    end

    private def invalidate_job_caches(jid : String, state : String) : Nil
      @cache_service.invalidate_job_cache(jid)
      @cache_service.invalidate_job_list_cache("#{state}_jobs")
    end

    private def build_state_jobs_response(
      jobs : Array(Hash(String, JSON::Any)),
      state : String,
      page : Int32,
      page_size : Int32,
      total_jobs : Int32? = nil,
    ) : Hash(String, JSON::Any)
      actual_total = total_jobs || jobs.size

      {
        "jobs"              => JSON::Any.new(jobs.map { |job| JSON::Any.new(job) }),
        "jobs_json"         => JSON::Any.new(jobs.to_json),
        "state"             => JSON::Any.new(state),
        "pagination"        => JSON::Any.new(build_pagination_response(page, page_size, actual_total)),
        "last_refreshed_at" => JSON::Any.new(Time.local.to_rfc3339),
        "jobs_count"        => JSON::Any.new(jobs.size.to_i64),
      }
    end

    private def build_empty_state_jobs_response(state : String, page : Int32, page_size : Int32) : Hash(String, JSON::Any)
      {
        "jobs"              => JSON::Any.new([] of JSON::Any),
        "jobs_json"         => JSON::Any.new("[]"),
        "state"             => JSON::Any.new(state),
        "pagination"        => JSON::Any.new(build_pagination_response(page, page_size, 0)),
        "last_refreshed_at" => JSON::Any.new(Time.local.to_rfc3339),
        "jobs_count"        => JSON::Any.new(0_i64),
      }
    end
  end
end
