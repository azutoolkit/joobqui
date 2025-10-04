module JoobQUI
  class Error::IndexPage
    include Response
    include Templates::Renderable

    def initialize(@page : Int32 = 1, @per_page : Int32 = 25)
    end

    def render
      view data: load_error_data
    end

    private def load_error_data
      # Always load fresh data from Redis on each page visit
      Log.info { "Loading fresh error data from Redis and job store" }

      # Force reload error data from Redis to bypass caching
      JoobQ.error_monitor.force_reload_from_redis

      # Load recent errors for statistics and table with pagination
      recent_errors = JoobQ.error_monitor.get_recent_errors_paginated(@page, @per_page)
      total_errors_count = JoobQ.error_monitor.get_recent_errors_count

      # Calculate statistics using fresh data (already reloaded above)
      total_errors = JoobQ.error_monitor.get_error_stats.values.sum
      recent_errors_count = recent_errors.size

      # Get unique error types and queues for overview cards
      error_types = recent_errors.map(&.error_type).uniq
      queue_names = recent_errors.map(&.queue_name).uniq

      # Initialize job lookup service to get fresh job data from Redis
      job_service = JobLookupService.new

      # Track job lookup statistics
      jobs_found = 0
      jobs_not_found = 0
      lookup_start_time = Time.monotonic

      # Serialize only the fields used in the template
      recent_errors_serializable = recent_errors.map do |error|
        # Always fetch fresh job data from Redis for each error
        job_data = job_service.get_job_info(error.job_id.to_s)

        # Track lookup results
        if job_data
          jobs_found += 1
        else
          jobs_not_found += 1
        end

        {
          job_id:         error.job_id.to_s,
          queue_name:     error.queue_name.to_s,
          error_type:     error.error_type.to_s,
          error_class:    error.error_class.to_s,
          error_message:  error.error_message.to_s,
          severity:       error.severity.to_s,
          retry_count:    error.retry_count.to_i64,
          occurred_at:    error.occurred_at.to_s,
          backtrace:      error.backtrace.map(&.to_s),
          worker_id:      error.worker_id.to_s,
          job_type:       error.job_type.to_s,
          system_context: error.system_context.transform_values(&.to_s),
          job_data:       job_data ? job_data["raw_data"]?.try(&.as_s) : nil,
          job_status:     job_data ? job_data["status"]?.try(&.as_s) : "unknown",
          job_queue:      job_data ? job_data["queue"]?.try(&.as_s) : error.queue_name.to_s,
          job_retries:    job_data ? job_data["retries"]?.try(&.as_i64) : 0_i64,
          job_expires:    job_data ? job_data["expires"]?.try(&.as_i64) : 0_i64,
          # Add timestamp when this data was loaded
          data_loaded_at: Time.local.to_rfc3339,
        }
      end

      # Log lookup performance
      lookup_duration = Time.monotonic - lookup_start_time
      Log.info {
        "Redis job lookup completed: #{jobs_found} found, #{jobs_not_found} not found, took #{lookup_duration.total_milliseconds.round(2)}ms"
      }

      # Create simplified error type overview (only type and count)
      errors_by_type = error_types.map do |type|
        errors = JoobQ.error_monitor.get_errors_by_type(type).first(10)
        {
          type:  type.to_s,
          count: errors.size.to_i64,
        }
      end

      # Create simplified queue overview (only queue and count)
      errors_by_queue = queue_names.map do |queue|
        errors = JoobQ.error_monitor.get_errors_by_queue(queue).first(10)
        {
          queue: queue.to_s,
          count: errors.size.to_i64,
        }
      end

      # Create pagination with total count
      pagination = Pagination.new(@page, @per_page, total_errors_count)
      # Errors are already paginated from Redis
      paginated_errors = recent_errors_serializable

      {
        total_errors:          total_errors,
        recent_errors:         paginated_errors,
        recent_errors_json:    paginated_errors.to_json,
        recent_errors_count:   recent_errors_count,
        errors_by_type:        errors_by_type,
        errors_by_type_count:  errors_by_type.size,
        errors_by_queue:       errors_by_queue,
        errors_by_queue_count: errors_by_queue.size,
        pagination:            pagination.to_h,
        # Add metadata about the data refresh
        last_refreshed_at:    Time.local.to_rfc3339,
        jobs_found_count:     jobs_found,
        jobs_not_found_count: jobs_not_found,
        lookup_duration_ms:   lookup_duration.total_milliseconds.round(2),
      }
    end
  end
end
