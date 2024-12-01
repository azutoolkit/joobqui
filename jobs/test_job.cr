struct TestJob
  include JoobQ::Job

  property x : Int32
  @retries = 3
  @queue = "Test"

  def initialize(@x : Int32)
    Log.info { "From TestJob: #{@x}"}
  end

  def perform
  end
end
