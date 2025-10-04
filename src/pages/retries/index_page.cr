module JoobQUI
  class Retries::IndexPage
    include Response
    include Templates::Renderable

    @metrics_service : JoobQPro::MetricsService = JoobQPro::MetricsService.new

    def initialize(@page : Int32 = 1, @per_page : Int32 = 25)
    end

    def render
      view data: load_retries_data
    end

    private def load_retries_data
      # Always load fresh data from Redis on each page visit
      Log.info { "Loading fresh retries data from Redis" }

      # Get all jobs from the delayed set (where retrying jobs are stored)
      all_delayed_jobs = JoobQ.store.list_sorted_set_jobs(
        set_name: "joobq:delayed_jobs",
        page_size: 1000
      )

      # Filter for jobs with "Retrying" status
      retrying_jobs = all_delayed_jobs.select do |job_json|
        begin
          parsed = JSON.parse(job_json)
          status = parsed["status"]?.try(&.as_s)
          status == "Retrying"
        rescue
          false
        end
      end

      # Initialize job lookup service to get fresh job data from Redis
      job_service = JobLookupService.new

      # Track job lookup statistics
      jobs_found = 0
      jobs_not_found = 0
      lookup_start_time = Time.monotonic

      # Process each retry job to get detailed information
      retries_serializable = retrying_jobs.map do |job_json|
        job_data = JSON.parse(job_json)
        jid = job_data["jid"]?.try(&.as_s) || "unknown"

        # Get additional job information from Redis
        job_info = job_service.get_job_info(jid)

        # Track lookup results
        if job_info
          jobs_found += 1
        else
          jobs_not_found += 1
        end

        # Get error information from error monitor if available
        error_info = get_error_info_for_job(jid)

        {
          jid:        jid,
          queue:      job_data["queue"]?.try(&.as_s?) || "unknown",
          status:     job_data["status"]?.try(&.as_s?) || "retrying",
          retries:    job_data["retries"]?.try(&.as_i64?) || 0_i64,
          expires:    job_data["expires"]?.try(&.as_i64?) || 0_i64,
          error:      job_data["error"]?.try(&.as_s?) || "No error message",
          created_at: job_data["created_at"]?.try(&.as_i64?) || 0_i64,
          # Additional job information from Redis lookup
          job_data:        job_info ? job_info["raw_data"]?.try(&.as_s?) : nil,
          current_status:  job_info ? job_info["status"]?.try(&.as_s?) : "retrying",
          current_queue:   job_info ? job_info["queue"]?.try(&.as_s?) : job_data["queue"]?.try(&.as_s?) || "unknown",
          current_retries: job_info ? job_info["retries"]?.try(&.as_i64?) : 0_i64,
          current_expires: job_info ? job_info["expires"]?.try(&.as_i64?) : 0_i64,
          # Error information from error monitor
          error_type:           error_info[:error_type],
          error_class:          error_info[:error_class],
          error_message:        error_info[:error_message],
          error_severity:       error_info[:error_severity],
          error_occurred_at:    error_info[:error_occurred_at],
          error_backtrace:      error_info[:error_backtrace],
          error_worker_id:      error_info[:error_worker_id],
          error_system_context: error_info[:error_system_context],
          # Timestamp when this data was loaded
          data_loaded_at: Time.local.to_rfc3339,
        }
      end

      # Log lookup performance
      lookup_duration = Time.monotonic - lookup_start_time
      Log.info {
        "Retries lookup completed: #{jobs_found} found, #{jobs_not_found} not found, took #{lookup_duration.total_milliseconds.round(2)}ms"
      }

      # Create pagination
      pagination = Pagination.new(@page, @per_page, retries_serializable.size)
      paginated_retries = pagination.paginate(retries_serializable)

      {
        retries:      paginated_retries,
        retries_json: paginated_retries.to_json,
        stats:        @metrics_service.global_metrics,
        pagination:   pagination.to_h,
        # Add metadata about the data refresh
        last_refreshed_at:    Time.local.to_rfc3339,
        jobs_found_count:     jobs_found,
        jobs_not_found_count: jobs_not_found,
        lookup_duration_ms:   lookup_duration.total_milliseconds.round(2),
      }
    end

    private def get_error_info_for_job(jid : String)
      # Try to get error information from the error monitor
      begin
        # Get recent errors and find one for this job
        recent_errors = JoobQ.error_monitor.get_recent_errors(1000)
        job_error = recent_errors.find { |error| error.job_id.to_s == jid }

        if job_error
          {
            :error_type           => job_error.error_type,
            :error_class          => job_error.error_class,
            :error_message        => job_error.error_message,
            :error_severity       => job_error.severity,
            :error_occurred_at    => job_error.occurred_at,
            :error_backtrace      => job_error.backtrace,
            :error_worker_id      => job_error.worker_id,
            :error_system_context => job_error.system_context,
          }
        else
          {
            :error_type           => nil,
            :error_class          => nil,
            :error_message        => nil,
            :error_severity       => nil,
            :error_occurred_at    => nil,
            :error_backtrace      => [] of String,
            :error_worker_id      => nil,
            :error_system_context => {} of String => String,
          }
        end
      rescue ex
        Log.warn { "Failed to get error info for job #{jid}: #{ex.message}" }
        {
          :error_type           => nil,
          :error_class          => nil,
          :error_message        => nil,
          :error_severity       => nil,
          :error_occurred_at    => nil,
          :error_backtrace      => [] of String,
          :error_worker_id      => nil,
          :error_system_context => {} of String => String,
        }
      end
    end
  end
end
