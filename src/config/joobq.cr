require "joobq"
require "joobq_pro"
require "../../jobs/*"

JoobQ.configure do |c|
  c.retries = 0 # Default retries for all jobs

  queue "email", 2, EmailJob # Optimized for minimal connection usage
  queue "fail", 1, FailJob   # Single worker for low-volume failed jobs
  queue "test", 2, TestJob   # Optimized for minimal connection usage

  # Optimized batch size for high availability
  c.worker_batch_size = ENV.fetch("WORKER_BATCH_SIZE", "50").to_i # Reduced to prevent connection exhaustion
  c.rest_api_enabled = ARGV.includes?("--worker")

  # Configure error monitoring
  error_monitoring(
    alert_thresholds: {
      "error" => 5,  # Alert after 5 errors
      "warn"  => 10, # Alert after 10 warnings
      "info"  => 20, # Alert after 20 info messages
    },
    time_window: 10.minutes, # 10-minute error tracking window
    max_recent_errors: 25    # Keep more recent errors for analysis
  )

  scheduler do
    cron("*/2 * * * * ") { TestJob.perform(x: 0) }
    every(1.hour, EmailJob)
    every(1.hour, FailJob)
  end

  use do |mw|
    mw << JoobQ::Middleware::Throttle.new
    mw << JoobQ::Middleware::Retry.new
    mw << JoobQ::Middleware::Timeout.new
    mw << JoobQPro::Middleware::Metrics.instance
  end
end
