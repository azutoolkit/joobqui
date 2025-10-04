struct TestJob
  include JoobQ::Job

  property x : Int32
  @retries = 0
  @queue = "Test"

  def initialize(@x : Int32)
    Log.info { "From TestJob: #{@x}" }
  end

  def perform
    random = Random.rand(100)
    Log.info { "From TestJob: #{@x} #{random}" }

    if random > 94
      raise "Test Job Bad Data: #{@x}"
    end
  end
end
