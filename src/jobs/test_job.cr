struct TestJob
  include JoobQ::Job

  @queue = "test"
  @retries = 1
  @max_retries = 1
  @expires = 1.day.from_now.to_unix_ms

  property x : Int32 = 0

  def initialize(@x : Int32 = 0)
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
