require "joobq"

JoobQ.configure do
  queue "email", 5, EmailJob
  queue "Fail", 1, FailJob
  queue "Test", 2, TestJob

  rest_api_enabled=false

  scheduler do
    cron "5 4 * * *" { TestJob.perform(x: 1) }
    delay TestJob.new(x: 1), for: 1.minute
    every 1.hour, EmailJob
  end
end
