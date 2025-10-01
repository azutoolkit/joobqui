struct EmailJob
  include JoobQ::Job

  @queue = "email"
  @retries = 3

  def initialize
  end

  def perform
    # random = Random.rand(100)

    # if random > 94
    #   raise "Bad"
    # end

    1 + 4
  rescue ex
    Log.error { "From EmailJob: #{ex.message}" }
    raise ex
  end
end
