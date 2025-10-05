struct EmailJob
  include JoobQ::Job

  @queue = "email"
  @retries = 3

  def initialize
  end

  def perform
    1 + 4
  rescue ex
    raise ex
  end
end
