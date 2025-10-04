struct FailJob
  include JoobQ::Job

  @queue = "Test"
  @retries = 1

  def initialize
    Log.info { "From FailJob" }
  end

  def perform
    Log.info { "From FailJob" }
    raise Exception.new("Custom Error From FailJob")
  end
end
