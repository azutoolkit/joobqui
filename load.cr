require "joobq"
require "joobq_pro"
require "colorize"
require "./jobs/*"

Colorize.enabled = false

1_000_000.times do |i|
  EmailJob.enqueue
  TestJob.enqueue(x: i)
  FailJob.enqueue
end
