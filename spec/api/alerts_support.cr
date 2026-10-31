require "./support"

# Helpers for the alert and notification-channel specs: a server with its own alert manager and channel store, a
# throwaway HTTP server standing in for Slack or PagerDuty, and a way to wait for the fibers that send.
module AlertSpec
  alias Notify = JoobQUI::Api::Notifications

  PUBLIC_IP = Socket::IPAddress.new("93.184.216.34", 0)

  # What a destination saw.
  record Hit, path : String, headers : HTTP::Headers, body : String

  # Answers every POST with the next status in `statuses` (200 when they run out) and remembers what it was sent.
  class Receiver
    getter hits = [] of Hit
    property statuses = [] of Int32
    property delay = 0.seconds
    getter port : Int32

    def initialize
      @server = HTTP::Server.new do |context|
        hits << Hit.new(context.request.path, context.request.headers, context.request.body.try(&.gets_to_end) || "")
        sleep @delay if @delay > 0.seconds
        status = @statuses.shift? || 200
        context.response.status_code = status
        context.response.headers["Location"] = "/elsewhere" if 300 <= status < 400
        context.response.print("ok")
      end
      @port = @server.bind_tcp("127.0.0.1", 0).port
      spawn { @server.listen }
      Fiber.yield
    end

    def url(path = "/hook/T000/B000/tokensecret123") : String
      "http://127.0.0.1:#{@port}#{path}"
    end

    def close : Nil
      @server.close
    end
  end

  def self.wait_for(seconds : Float64 = 3.0, &) : Bool
    deadline = Time.instant + seconds.seconds
    until yield
      return false if Time.instant > deadline

      sleep 10.milliseconds
    end
    true
  end

  # Names that "resolve" to a public address without asking DNS.
  def self.public_resolver : Notify::Egress::Resolver
    ->(_host : String) { [PUBLIC_IP] }
  end

  def self.fast_dispatcher(store : Notify::ChannelStore, egress : Notify::Egress, mailer : Notify::Dispatcher::Mailer = Notify::Dispatcher.no_mailer,
                           redis : ::Redis::PooledClient? = nil) : Notify::Dispatcher
    Notify::Dispatcher.new(store, egress, mailer, [5.milliseconds, 5.milliseconds], redis)
  end

  record Built, server : JoobQUI::Api::Server, alerts : JoobQPro::Alerting::AlertManager, channels : Notify::MemoryChannelStore,
    mails : Array({String, String, String}), audit : JoobQUI::Api::MemoryAuditLog

  def self.build(egress : Notify::Egress = Notify::Egress.new(false, public_resolver), mailer : Notify::Dispatcher::Mailer? = nil, audit_log : JoobQUI::Api::MemoryAuditLog = JoobQUI::Api::MemoryAuditLog.new) : Built
    mails = [] of {String, String, String}
    alerts = JoobQPro::Alerting::AlertManager.new
    channels = Notify::MemoryChannelStore.new
    authenticator = JoobQUI::Api::Authenticators.new([
      JoobQUI::Api::BearerTokens.new([JoobQUI::Api::BearerTokens.hash(ApiSpec::TOKEN)]),
      JoobQUI::Api::SessionCookie.new(-> { ApiSpec.browser.user.try { |name| JoobQUI::Api::Principal.new(name, cookie: true, role: ApiSpec.browser.role) } }),
    ] of JoobQUI::Api::Authenticator)
    mailer ||= ->(to : String, subject : String, html : String) { mails << {to, subject, html}; nil }
    server = JoobQUI::Api::Server.new(authenticator, {"joobqui" => "spec"}, ApiSpec.credentials,
      JoobQUI::Api::StaticQueues.new({"default" => 1}), ApiSpec.store, alerts: alerts, channels: channels, mailer: mailer, egress: egress, audit: audit_log)
    Built.new(server, alerts, channels, mails, audit_log)
  end

  def self.sign_in(role : JoobQUI::Api::Role) : Hash(String, String)
    ApiSpec.browser.user = "#{role.wire}@example.com"
    ApiSpec.browser.role = role
    {} of String => String
  end
end
