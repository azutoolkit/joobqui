struct FailJob
  include JoobQ::Job

  @queue = "fail"
  @retries = 0

  def initialize
  end

  def perform
    raise Exception.new("Custom Error From FailJob")
  end
end
