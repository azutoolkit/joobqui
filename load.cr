require "joobq"
require "joobq_pro"
require "colorize"
require "./jobs/*"

Colorize.enabled = false

# Attach RedisLogBackend to the global logger

1000000.times do |i|
  EmailJob.enqueue
  TestJob.enqueue(x: i)
  FailJob.enqueue
end
