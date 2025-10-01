struct FailJob
  include JoobQ::Job
  @queue = "Fail"
  @retries = 1

  def initialize
  end

  def perform
    # raise Exception.new("Testing")
  end
end
