require "./support"

# What a dedicated Redis connection waits for decides its command timeout: a blocking stream read ends by itself, a
# subscription is silent until something is published.
describe "the server's dedicated Redis connections" do
  it "gives the SDK gateway's listener a connection without a command timeout" do
    # With the stream's connection the subscription ended after every 10 quiet seconds ("SDK notification listener
    # lost its connection; reconnecting"), and the gateway heard no notification while it subscribed again.
    connection = ApiSpec.server.sdk_gateway.notifier.@connect.call
    begin
      connection.@command_timeout.should be_nil
    ensure
      connection.close
    end
  end

  it "keeps the stream's blocking read on a timeout that outlasts it" do
    connection = JoobQUI::Api::Server.connect
    begin
      connection.@command_timeout.should eq(JoobQUI::Api::Stream::Hub::BLOCK_MS.milliseconds + 8.seconds)
    ensure
      connection.close
    end
  end
end
