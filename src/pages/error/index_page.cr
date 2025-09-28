module JoobQUI
  class Error::IndexPage
    include Response
    include Templates::Renderable

    def render
      # Add some sample data for testing if no errors exist
      if recent_errors.empty?
        add_sample_errors
      end

      view data: {
        error_stats: error_stats,
        total_errors: total_errors,
        recent_errors: recent_errors_serializable,
        recent_errors_count: recent_errors.size,
        errors_by_type: errors_by_type,
        errors_by_type_count: errors_by_type.size,
        errors_by_queue: errors_by_queue,
        errors_by_queue_count: errors_by_queue.size,
        alert_thresholds: alert_thresholds
      }
    end

    private def error_stats
      JoobQ.error_monitor.get_error_stats
    end

    private def total_errors
      error_stats.values.sum
    end

    private def recent_errors
      JoobQ.error_monitor.get_recent_errors(50)
    end

    private def recent_errors_serializable
      recent_errors.map do |error|
        {
          job_id: error.job_id,
          queue_name: error.queue_name,
          worker_id: error.worker_id,
          job_type: error.job_type,
          error_type: error.error_type,
          error_message: error.error_message,
          error_class: error.error_class,
          backtrace: error.backtrace,
          occurred_at: error.occurred_at,
          retry_count: error.retry_count,
          job_data: error.job_data,
          system_context: error.system_context,
          error_cause: error.error_cause,
          severity: error.severity
        }
      end
    end

    private def errors_by_type
      error_types = recent_errors.map(&.error_type).uniq
      error_types.map do |type|
        errors = JoobQ.error_monitor.get_errors_by_type(type).first(10)
        {
          type: type,
          count: errors.size,
          errors: errors.map do |error|
            {
              job_id: error.job_id,
              queue_name: error.queue_name,
              worker_id: error.worker_id,
              job_type: error.job_type,
              error_type: error.error_type,
              error_message: error.error_message,
              error_class: error.error_class,
              backtrace: error.backtrace,
              occurred_at: error.occurred_at,
              retry_count: error.retry_count,
              job_data: error.job_data,
              system_context: error.system_context,
              error_cause: error.error_cause,
              severity: error.severity
            }
          end
        }
      end
    end

    private def errors_by_queue
      queue_names = recent_errors.map(&.queue_name).uniq
      queue_names.map do |queue|
        errors = JoobQ.error_monitor.get_errors_by_queue(queue).first(10)
        {
          queue: queue,
          count: errors.size,
          errors: errors.map do |error|
            {
              job_id: error.job_id,
              queue_name: error.queue_name,
              worker_id: error.worker_id,
              job_type: error.job_type,
              error_type: error.error_type,
              error_message: error.error_message,
              error_class: error.error_class,
              backtrace: error.backtrace,
              occurred_at: error.occurred_at,
              retry_count: error.retry_count,
              job_data: error.job_data,
              system_context: error.system_context,
              error_cause: error.error_cause,
              severity: error.severity
            }
          end
        }
      end
    end

    private def alert_thresholds
      JoobQ.error_monitor.alert_thresholds
    end

    private def add_sample_errors
      # Create sample error contexts for demonstration
      error1 = JoobQ::ErrorContext.new(
        job_id: "job_001",
        queue_name: "email_queue",
        job_type: "EmailJob",
        error_type: "connection_error",
        error_message: "Failed to connect to SMTP server",
        error_class: "Socket::ConnectError",
        backtrace: ["/app/jobs/email_job.cr:15:in 'send_email'", "/app/jobs/email_job.cr:8:in 'perform'"],
        retry_count: 2,
        worker_id: "worker_001",
        error_cause: "Connection timeout",
        system_context: {"queue_workers" => "5", "queue_running_workers" => "3", "system_time" => Time.local.to_rfc3339}
      )

      error2 = JoobQ::ErrorContext.new(
        job_id: "job_002",
        queue_name: "processing_queue",
        job_type: "ProcessJob",
        error_type: "validation_error",
        error_message: "Invalid input data format",
        error_class: "ArgumentError",
        backtrace: ["/app/jobs/process_job.cr:22:in 'validate_data'", "/app/jobs/process_job.cr:10:in 'perform'"],
        retry_count: 0,
        worker_id: "worker_002",
        error_cause: nil,
        system_context: {"queue_workers" => "3", "queue_running_workers" => "2", "system_time" => Time.local.to_rfc3339}
      )

      error3 = JoobQ::ErrorContext.new(
        job_id: "job_003",
        queue_name: "email_queue",
        job_type: "EmailJob",
        error_type: "timeout_error",
        error_message: "Request timed out after 30 seconds",
        error_class: "IO::TimeoutError",
        backtrace: ["/app/jobs/email_job.cr:25:in 'send_email'", "/app/jobs/email_job.cr:8:in 'perform'"],
        retry_count: 1,
        worker_id: "worker_001",
        error_cause: "Network timeout",
        system_context: {"queue_workers" => "5", "queue_running_workers" => "3", "system_time" => Time.local.to_rfc3339}
      )

      # Record the errors
      JoobQ.error_monitor.record_error(error1)
      JoobQ.error_monitor.record_error(error2)
      JoobQ.error_monitor.record_error(error3)
    end
  end
end
