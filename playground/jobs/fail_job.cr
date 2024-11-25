struct FailJob
  include JoobQ::Job
  @queue = "Fail"
  @retries = 1

  def initialize
  end

  def perform
    raise Exception.new("Testing")
  rescue ex : Exception
    Raven.capture(ex)
  end
end
