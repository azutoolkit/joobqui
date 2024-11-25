require "joobq"
require "simplog"
require "colorize"
require "../src/joobqui.cr"
require "./jobs/*"

Colorize.enabled = false

JoobQ.configure do
  queue "email", 5, EmailJob
  # queue "Fail", 1, FailJob, throttle: { limit: 3, period: 1.second }
  queue "Test", 2, TestJob

  scheduler do
    cron("*/2 * * * * ") { TestJob.perform(x: 1) }
    cron("*/5 4-5 * * *") { TestJob.perform(x: 1) }
    every(1.hour, EmailJob)
  end
end
