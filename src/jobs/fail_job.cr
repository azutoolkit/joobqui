struct FailJob
  include JoobQ::Job

  @queue = "fail"
  @retries = 0
  @max_retries = 0
  @expires = 1.day.from_now.to_unix_ms

  def initialize
  end

  def perform
    raise Exception.new("Custom Error From FailJob")
  end
end
