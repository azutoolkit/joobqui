require "joobq"
require "joobq_pro"
require "colorize"
require "./jobs/*"

Colorize.enabled = false

JoobQ.configure do |c|
  # Redis store is already configured with proper pool settings via ENV vars

  queue "email", 2, EmailJob      # Optimized for minimal connection usage
  queue "Fail", 1, FailJob        # Single worker for low-volume failed jobs
  queue "Test", 2, TestJob        # Optimized for minimal connection usage

  c.worker_batch_size = 15        # Increased batch size to reduce connection frequency
  c.rest_api_enabled = ARGV.includes?("--worker")

  # Configure error monitoring
  error_monitoring(
    alert_thresholds: {
      "error" => 5,    # Alert after 5 errors
      "warn"  => 10,   # Alert after 10 warnings
      "info"  => 20    # Alert after 20 info messages
    },
    time_window: 10.minutes,  # 10-minute error tracking window
    max_recent_errors: 200    # Keep more recent errors for analysis
  )

  # scheduler do
  #   cron("*/2 * * * * ") { TestJob.perform(x: 1) }
  #   cron("*/5 4-5 * * *") { TestJob.perform(x: 1) }
  #   every(1.hour, EmailJob)
  # end

  use do |mw|
    mw << JoobQ::Middleware::Throttle.new
    mw << JoobQ::Middleware::Retry.new
    mw << JoobQ::Middleware::Timeout.new
    mw << JoobQPro::Middleware::Metrics.instance
  end
end

# Attach RedisLogBackend to the global logger
Log.setup do |c|
  c.bind "*", :info, JoobQPro::Log::Backend.new("ws://localhost:4000/joobq/logs")
end

JoobQ.forge
