require "json"
require "openssl/hmac"

module JoobQUI::Api::Notifications
  # What one send came to.
  record Delivery, ok : Bool, attempts : Int32, status : Int32?, error : String?

  # Sends alert events to the stored channels: one fiber per channel, so a slow destination holds up no other, each with
  # retries and growing pauses between them. Nothing it logs or returns contains a URL or key.
  class Dispatcher
    Log = ::Log.for("joobqui.alerts.notify")

    # Pauses before the second and third try. A destination that is down for longer than this loses the notification
    # (the alert stays on the Alerts page).
    BACKOFF = [1.second, 5.seconds]
    # How long the same rule and event are not sent again. Several console instances all see an alert; the first sends.
    DEDUP_FOR = 120

    alias Mailer = (String, String, String) -> Nil

    getter egress : Egress

    def initialize(@store : ChannelStore, @egress : Egress = Egress.new, @mailer : Mailer = Dispatcher.no_mailer,
                   @backoff : Array(Time::Span) = BACKOFF, @redis : Redis::PooledClient? = nil)
      @seen = [] of String
      @mutex = Mutex.new
    end

    def self.no_mailer : Mailer
      ->(_to : String, _subject : String, _html : String) { raise "Email delivery is not configured (set SMTP_HOST and SMTP_USERNAME)" }
    end

    # `event` is "fired" or "resolved". Returns at once; the sends run in their own fibers.
    def notify(event : String, alert : JoobQPro::Alerting::Alert) : Nil
      return unless first_time?(event, alert)

      @store.all.each do |destination|
        next unless destination.wants?(alert.severity)

        spawn(name: "alert-notify-#{destination.id}") { deliver(destination, event, alert) }
      end
    rescue ex
      Log.error(exception: ex) { "Could not list the notification channels" }
    end

    # Sends with the retries, and says how it went. `tries` is 1 for a test.
    def deliver(destination : Destination, event : String, alert : JoobQPro::Alerting::Alert, tries : Int32 = @backoff.size + 1) : Delivery
      attempt = 0
      loop do
        attempt += 1
        begin
          status = send_once(destination, event, alert)
          Log.info { "Alert #{event} sent to channel #{destination.name.inspect} (#{destination.kind.wire}) after #{attempt} #{attempt == 1 ? "try" : "tries"}" }
          return Delivery.new(true, attempt, status, nil)
        rescue ex
          again = !ex.is_a?(Refused) && (ex.is_a?(DeliveryFailed) ? ex.retry? : !ex.is_a?(ArgumentError))
          message = scrub(ex.message.to_s, destination)
          if again && attempt < tries
            Log.warn { "Alert #{event} to channel #{destination.name.inspect} failed (#{message}); try #{attempt} of #{tries}" }
            sleep @backoff[attempt - 1]? || @backoff.last
          else
            Log.error { "Alert #{event} to channel #{destination.name.inspect} (#{destination.kind.wire}) failed after #{attempt} #{attempt == 1 ? "try" : "tries"}: #{message}" }
            return Delivery.new(false, attempt, ex.as?(DeliveryFailed).try(&.http_status), message)
          end
        end
      end
    end

    # A sample alert to one channel, tried once so that the answer is quick.
    def test(destination : Destination) : Delivery
      sample = JoobQPro::Alerting::Alert.new(rule_id: "test", rule_name: "Test notification", severity: JoobQPro::Alerting::AlertSeverity::Info,
        metric: "test", current_value: 1.0, threshold: 0.0, message: "This is a test from JoobQUI. Nothing is wrong.", id: "test-#{Random::Secure.hex(6)}")
      deliver(destination, "test", sample, tries: 1)
    end

    private def send_once(destination : Destination, event : String, alert : JoobQPro::Alerting::Alert) : Int32?
      case destination.kind
      in .email?
        to = destination.email || raise ArgumentError.new("The channel has no email address")
        @mailer.call(to, subject(event, alert), email_body(event, alert))
        nil
      in .slack?
        post(destination, {text: headline(event, alert)}.to_json)
      in .pagerduty?
        post(destination, pagerduty_body(destination, event, alert))
      in .webhook?
        body = webhook_body(event, alert)
        headers = HTTP::Headers.new
        destination.secret.try do |key|
          stamp = Time.utc.to_unix.to_s
          headers["X-JoobQUI-Timestamp"] = stamp
          headers["X-JoobQUI-Signature"] = "sha256=#{OpenSSL::HMAC.hexdigest(:sha256, key, "#{stamp}.#{body}")}"
        end
        post(destination, body, headers)
      end
    end

    private def post(destination : Destination, body : String, headers : HTTP::Headers = HTTP::Headers.new) : Int32
      headers["Content-Type"] = "application/json"
      headers["User-Agent"] = "JoobQUI-Alerts"
      @egress.post(destination.target || raise(ArgumentError.new("The channel has no URL")), body, headers)
    end

    private def headline(event : String, alert : JoobQPro::Alerting::Alert) : String
      label = event == "fired" ? alert.severity.to_s.upcase : event.upcase
      "[#{label}] #{alert.rule_name}: #{alert.message}"
    end

    private def subject(event : String, alert : JoobQPro::Alerting::Alert) : String
      headline(event, alert).gsub(/[\r\n]+/, " ")[0, 200]
    end

    private def email_body(event : String, alert : JoobQPro::Alerting::Alert) : String
      "<p><strong>#{HTML.escape(headline(event, alert))}</strong></p>" \
      "<p>Metric #{HTML.escape(alert.metric)} is #{alert.current_value} (threshold #{alert.threshold}).</p>" \
      "<p>Triggered #{alert.triggered_at.to_rfc3339}.</p>"
    end

    private def webhook_body(event : String, alert : JoobQPro::Alerting::Alert) : String
      {event: event, sent_at: Time.utc.to_unix_ms, alert: Views::Alert.from(alert)}.to_json
    end

    # PagerDuty Events API v2. `dedup_key` ties a resolve to its trigger.
    private def pagerduty_body(destination : Destination, event : String, alert : JoobQPro::Alerting::Alert) : String
      severity = case alert.severity
                 in .info?     then "info"
                 in .warning?  then "warning"
                 in .error?    then "error"
                 in .critical? then "critical"
                 end
      {
        routing_key:  destination.secret,
        event_action: event == "resolved" ? "resolve" : "trigger",
        dedup_key:    "joobqui-#{alert.rule_id}",
        payload:      {summary: headline(event, alert)[0, 1024], source: "joobqui", severity: severity, component: alert.queue,
                  custom_details: {metric: alert.metric, value: alert.current_value, threshold: alert.threshold}},
      }.to_json
    end

    # Takes the channel's URL, its token and its key out of a message, wherever they turned up.
    private def scrub(message : String, destination : Destination) : String
      destination.secrets.reduce(message) { |text, secret| text.gsub(secret, "[redacted]") }
    end

    # Each alert is sent once per event here, and once per rule and event across instances (Redis `SET NX`). Redis being
    # unreachable does not stop a notification.
    private def first_time?(event : String, alert : JoobQPro::Alerting::Alert) : Bool
      key = "#{event}:#{alert.id}"
      @mutex.synchronize do
        return false if @seen.includes?(key)

        @seen << key
        @seen.shift if @seen.size > 2000
      end
      return true unless redis = @redis

      redis.set("joobqui:alerts:notified:#{event}:#{alert.rule_id}", "1", ex: DEDUP_FOR, nx: true) == "OK"
    rescue Redis::Error
      true
    end
  end

  # Hands the alert manager's events to the dispatcher. The manager calls its handlers when an alert fires, resolves or
  # is acknowledged; only the first two leave the building.
  class AlertNotifier < JoobQPro::Alerting::AlertHandler
    def initialize(@dispatcher : Dispatcher)
    end

    def on_alert_fired(alert : JoobQPro::Alerting::Alert)
      @dispatcher.notify("fired", alert)
    end

    def on_alert_resolved(alert : JoobQPro::Alerting::Alert)
      @dispatcher.notify("resolved", alert)
    end

    def on_alert_acknowledged(alert : JoobQPro::Alerting::Alert)
    end
  end
end
