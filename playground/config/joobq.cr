class ErrorReporter
  include JoobQ::Middleware

  def matches?(job : JoobQ::Job, queue : JoobQ::BaseQueue) : Bool
    true
  end

  def call(job : JoobQ::Job, queue : JoobQ::BaseQueue, next_middleware : ->) : Nil
    begin
      next_middleware.call
    rescue ex : Exception
      Raven.capture(ex)
    end
  end
end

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
    # mw << ErrorReporter.new
  end
end
