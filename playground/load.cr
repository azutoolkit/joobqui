require "joobq"
require "../src/config/joobq"
require "../src/jobs/*"


1_000_000.times do
  EmailJob.enqueue
  # FailJob.enqueue
end
