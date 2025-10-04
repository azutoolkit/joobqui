module JoobQUI
  class Processing::IndexPage
    include Response
    include Templates::Renderable

    @queue_name : String = "joobq:processing:*"
    @metrics_service : JoobQPro::MetricsService = JoobQPro::MetricsService.new

    def initialize(@page : Int32 = 1, @per_page : Int32 = 25)
    end

    def render
      view data: load_processing_data
    end

    private def load_processing_data
      # Always load fresh data from Redis on each page visit
      Log.info { "Loading fresh processing data from Redis for page #{@page} (#{@per_page} per page)" }

      # Get processing jobs for the current page only
      job_repository = JobRepository.new
      processing_jobs_raw = job_repository.find_all_by_state("processing", @page, @per_page)
      total_count = job_repository.count_by_state("processing")

      # Initialize job lookup service to get additional job data
      job_service = JobLookupService.new

      # Track job lookup statistics
      jobs_found = 0
      jobs_not_found = 0
      lookup_start_time = Time.monotonic

      # Extract all JIDs first for batch operations
      job_data_list = processing_jobs_raw.map do |job_json|
        job_data = JSON.parse(job_json)
        jid = job_data["jid"]?.try(&.as_s) || "unknown"
        {job_json, job_data, jid}
      end

      jids = job_data_list.map { |_, _, jid| jid }

      # Batch lookup for job information
      job_info_batch = job_service.get_job_info_batch(jids)

      # Batch lookup for error information
      error_info_batch = JoobQ.error_monitor.get_errors_for_jobs_batch(jids)

      # Process each processing job with pre-fetched data
      processing_serializable = job_data_list.map do |job_json, job_data, jid|
        # Get pre-fetched job information
        job_info = job_info_batch[jid]?

        # Track lookup results
        if job_info
          jobs_found += 1
        else
          jobs_not_found += 1
        end

        # Get pre-fetched error information
        error_info = get_error_info_from_batch(error_info_batch[jid]?)

        {
          jid:        jid,
          queue:      job_data["queue"]?.try(&.as_s?) || "unknown",
          status:     job_data["status"]?.try(&.as_s?) || "processing",
          retries:    job_data["retries"]?.try(&.as_i64?) || 0_i64,
          expires:    job_data["expires"]?.try(&.as_i64?) || 0_i64,
          error:      job_data["error"]?.try(&.as_s?) || "No error message",
          created_at: job_data["created_at"]?.try(&.as_i64?) || 0_i64,
          # Additional job information from Redis lookup
          job_data:        job_info ? job_info["raw_data"]?.try(&.as_s?) : nil,
          current_status:  job_info ? job_info["status"]?.try(&.as_s?) : "processing",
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
        "Processing jobs lookup completed: #{jobs_found} found, #{jobs_not_found} not found, took #{lookup_duration.total_milliseconds.round(2)}ms"
      }

      # Create pagination with total count
      pagination = Pagination.new(@page, @per_page, total_count)
      # Jobs are already paginated from Redis
      paginated_processing = processing_serializable

      {
        processing:      paginated_processing,
        processing_json: paginated_processing.to_json,
        stats:           @metrics_service.global_metrics,
        pagination:      pagination.to_h,
        # Add metadata about the data refresh
        last_refreshed_at:    Time.local.to_rfc3339,
        jobs_found_count:     jobs_found,
        jobs_not_found_count: jobs_not_found,
        lookup_duration_ms:   lookup_duration.total_milliseconds.round(2),
      }
    end

    private def get_error_info_from_batch(job_error : JoobQ::ErrorContext?)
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
    end

    private def get_error_info_for_job(jid : String)
      # Try to get error information from the error monitor

      # Get recent errors and find one for this job
      recent_errors = JoobQ.error_monitor.get_recent_errors(1000)
      job_error = recent_errors.find { |error| error.job_id.to_s == jid }

      get_error_info_from_batch(job_error)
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
