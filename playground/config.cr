require "joobq"
require "simplog"
require "colorize"
require "../src/joobqui.cr"
require "./jobs/*"

Colorize.enabled = false

module JoobQ
Log.setup(
  sources: "*",
  level: :trace,
  backend: SimpLog::FileBackend.new(filename: "./logs/joobq.log")
)
end

JoobQ.configure do
  queue "email", 5, EmailJob
  queue "Fail", 1, FailJob
  queue "Test", 2, TestJob

  # scheduler do
  #   cron("5 4 * * *") { TestJob.perform(x: 1) }
  #   delay(TestJob.new(x: 1), delay_time: 1.minute)
  #   every(1.hour, EmailJob)
  # end
end

