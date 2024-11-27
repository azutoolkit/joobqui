require "./config"

100.times do |i|
  EmailJob.enqueue
end
