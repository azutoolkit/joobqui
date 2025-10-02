struct EmailJob
  include JoobQ::Job

  @queue = "email"
  @retries = 3

  def initialize
  end

  def perform
    Log.info { "From EmailJob JID: #{@jid}" }

    1 + 4
  rescue ex
    Log.error { "From EmailJob: #{ex.message}" }
    raise ex
  end
end
