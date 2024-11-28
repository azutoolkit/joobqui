require "./config"

1000000.times do |i|
  EmailJob.enqueue
  TestJob.enqueue(x: i)
  FailJob.enqueue
end
