require "raven"
require "joobq"
require "simplog"
require "colorize"
require "../src/joobqui.cr"
require "./jobs/*"

Log.builder.bind "*", :info, Raven::LogBackend.new(
  record_breadcrumbs: true,
  capture_exceptions: false,
  capture_all: false,
)
Raven.configure do |config|
  config.dsn = "https://0bc7049efa349f54e85865c2e38d862e@o312432.ingest.us.sentry.io/4508356363026432"
  config.environments = %w(development staging production)
  config.async = true
  config.current_environment = "development"
end

class CrashReporter
  include JoobQ::Middleware

  def matches?(job : JoobQ::Job, queue : JoobQ::BaseQueue) : Bool
    true
  end

  def call(job : JoobQ::Job, queue : JoobQ::BaseQueue, next_middleware : ->) : Nil
    begin
      next_middleware.call
    rescue ex : Exception
      Log.info &.emit(" Crash Reporter #{ex}")

      Raven.capture(ex)
      raise ex
    end
  end
end

Colorize.enabled = false

JoobQ.configure do
  queue "email", 5, EmailJob
  queue "Fail", 1, FailJob, throttle: {limit: 1, period: 10.seconds}
  queue "Test", 2, TestJob

  scheduler do
    cron("*/2 * * * * ") { TestJob.perform(x: 1) }
    cron("*/5 4-5 * * *") { TestJob.perform(x: 1) }
    every(1.hour, EmailJob)
  end

  use do |mw|
    mw << JoobQ::Middleware::Throttle.new
    mw << JoobQ::Middleware::Retry.new
    mw << JoobQ::Middleware::Timeout.new
    mw << CrashReporter.new
  end
end
