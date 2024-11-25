require "./config"

1000000.times do |x|
  # EmailJob.enqueue
  FailJob.enqueue
  # TestJob.enqueue(x: x)
rescue
  puts "Failed to enqueue job"
end
