struct EmailJob
  include JoobQ::Job

  @queue = "email"
  @retries = 3

  def initialize
  end

  def perform
    # random = Random.rand(100)

    # if random > 98
    #   raise "Bad"
    # end

    puts "Sending email..."
  end
end
