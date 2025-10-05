require "joobq"
require "joobq_pro"
require "colorize"
require "./jobs/*"

Colorize.enabled = false

# Attach RedisLogBackend to the global logger

# Reduced load for connection pool testing
# Original: 500,000 jobs (1.5M total operations)
# New: 10,000 jobs (30K total operations) to prevent connection exhaustion
1_000_000.times do |i|
  EmailJob.enqueue
  TestJob.enqueue(x: i)
  # FailJob.enqueue
end
