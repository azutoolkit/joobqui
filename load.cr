require "joobq"
require "joobq_pro"
require "colorize"
require "./jobs/*"

Colorize.enabled = false

# Attach RedisLogBackend to the global logger

JoobQ.configure do |c|
  # Redis store is already configured with proper pool settings via ENV vars
  queue "email", 2, EmailJob      # Optimized for minimal connection usage
  queue "Fail", 1, FailJob        # Single worker for low-volume failed jobs
  queue "Test", 2, TestJob        # Optimized for minimal connection usage

  # c.rest_api_enabled = ARGV.includes?("--worker")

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

1_000_000.times do |i|
  EmailJob.enqueue
  TestJob.enqueue(x: i)
  FailJob.enqueue
end
