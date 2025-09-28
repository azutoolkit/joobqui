require "joobq"
require "joobq_pro"
require "colorize"
require "./jobs/*"

Colorize.enabled = false

JoobQ.configure do |c|
  queue "email", 5, EmailJob
  queue "Fail", 5, FailJob
  queue "Test", 5, TestJob

  c.worker_batch_size = 15
  c.rest_api_enabled = ARGV.includes?("--worker")

  scheduler do
    cron("*/2 * * * * ") { TestJob.perform(x: 1) }
    cron("*/5 4-5 * * *") { TestJob.perform(x: 1) }
    every(1.hour, EmailJob)
  end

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
