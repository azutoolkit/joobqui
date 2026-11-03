require "json"
require "openssl/hmac"

module JoobQUI::Api::Notifications
  # What one send came to.
  record Delivery, ok : Bool, attempts : Int32, status : Int32?, error : String?

  # Pure channel-specific payload builders and signing strategies for alert notifications.
  module Formatters
    def self.headline(event : String, alert : JoobQPro::Alerting::Alert) : String
      label = event == "fired" ? alert.severity.to_s.upcase : event.upcase
      "[#{label}] #{alert.rule_name}: #{alert.message}"
    end

    # One line of plain text: no line breaks or other control characters, whatever a rule was named.
    def self.line(text : String) : String
      Api.clean(text.gsub(/\p{Cc}+/, " "), 1000)
    end

    def self.email_subject(event : String, alert : JoobQPro::Alerting::Alert) : String
      line(headline(event, alert))[0, 200]
    end

    def self.email_body(event : String, alert : JoobQPro::Alerting::Alert) : String
      "<p><strong>#{HTML.escape(line(headline(event, alert)))}</strong></p>" \
      "<p>Metric #{HTML.escape(line(alert.metric))} is #{alert.current_value} (threshold #{alert.threshold}).</p>" \
      "<p>Triggered #{alert.triggered_at.to_rfc3339}.</p>"
    end

    # Slack reads `<!channel>`, `<@U123>` and `<https://…|label>` inside text; escaping the three characters it
    # documents turns a rule named "<!channel>" into plain words instead of a page to everyone.
    def self.slack_body(event : String, alert : JoobQPro::Alerting::Alert) : String
      escaped = line(headline(event, alert)).gsub('&', "&amp;").gsub('<', "&lt;").gsub('>', "&gt;")
      {text: escaped}.to_json
    end

    # PagerDuty Events API v2. `dedup_key` ties a resolve to its trigger.
    def self.pagerduty_body(destination : Destination, event : String, alert : JoobQPro::Alerting::Alert) : String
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

    def self.webhook_request(destination : Destination, event : String, alert : JoobQPro::Alerting::Alert) : {String, HTTP::Headers}
      body = {event: event, sent_at: Time.utc.to_unix_ms, alert: Views::Alert.from(alert)}.to_json
      headers = HTTP::Headers.new
      headers["X-JoobQUI-Delivery"] = "#{event}:#{alert.id}"
      destination.secret.try do |key|
        stamp = Time.utc.to_unix.to_s
        headers["X-JoobQUI-Timestamp"] = stamp
        headers["X-JoobQUI-Signature"] = "sha256=#{OpenSSL::HMAC.hexdigest(:sha256, key, "#{stamp}.#{body}")}"
      end
      {body, headers}
    end
  end

  # Sends alert events to the stored channels: one fiber per channel, so a slow destination holds up no other, each with
  # retries and growing pauses between them. Nothing it logs or returns contains a URL or key.
  class Dispatcher
    Log = ::Log.for("joobqui.alerts.notify")

    # Pauses before the second and third try. A destination that is down for longer than this loses the notification
    # (the alert stays on the Alerts page).
    BACKOFF = [1.second, 5.seconds]
    # How long a sent event is remembered, so that the same alert's event is not sent twice (a re-fire is a new alert, with a new id).
    DEDUP_FOR = 120

    alias Mailer = (String, String, String) -> Nil

    getter egress : Egress

    def initialize(@store : ChannelStore, @egress : Egress = Egress.new, @mailer : Mailer = Dispatcher.no_mailer,
                   @backoff : Array(Time::Span) = BACKOFF, @redis : ::Redis::PooledClient? = nil, @leader : -> Bool = -> { true })
      @seen = [] of String
      @mutex = Sync::Mutex.new
      @inflight = Atomic(Int32).new(0)
    end

    # Waits until every send started so far has finished (for specs and for shutting down). False when it takes longer than `seconds`.
    def wait_idle(seconds : Float64 = 5.0) : Bool
      deadline = Time.instant + seconds.seconds
      while @inflight.get > 0
        return false if Time.instant > deadline

        sleep 5.milliseconds
      end
      true
    end

    def self.no_mailer : Mailer
      ->(_to : String, _subject : String, _html : String) { raise DeliveryFailed.new("Email delivery is not configured (set SMTP_HOST and SMTP_USERNAME)", retry: false) }
    end

    # `event` is "fired" or "resolved". Returns at once; the sends run in their own fibers. Nothing is remembered as sent
    # until there is a channel to send it to, so adding the first channel later does not lose the next event.
    def notify(event : String, alert : JoobQPro::Alerting::Alert) : Nil
      return unless @leader.call # only the instance holding the "alerts" lease sends

      destinations = begin
        @store.all.select(&.wants?(alert.severity))
      rescue ex
        Log.error(exception: ex) { "Could not read the notification channels; #{event} alert #{Api.clean(alert.rule_name, 120).inspect} was not sent" }
        return
      end
      return if destinations.empty?
      return unless first_time?(event, alert)

      destinations.each do |destination|
        @inflight.add(1)
        spawn(name: "alert-notify-#{destination.id}") do
          deliver(destination, event, alert)
        ensure
          @inflight.sub(1)
        end
      end
    end

    # Sends with the retries, and says how it went. `tries` is 1 for a test.
    def deliver(destination : Destination, event : String, alert : JoobQPro::Alerting::Alert, tries : Int32 = @backoff.size + 1) : Delivery
      attempt = 0
      loop do
        attempt += 1
        begin
          status = send_once(destination, event, alert)
          Log.info { "Alert #{event} sent to channel #{Api.clean(destination.name, 80).inspect} (#{destination.kind.wire}) after #{attempt} #{attempt == 1 ? "try" : "tries"}" }
          return Delivery.new(true, attempt, status, nil)
        rescue ex
          again = ex.is_a?(DeliveryFailed) && ex.retry?
          message = scrub(ex.message.to_s, destination)
          if again && attempt < tries
            Log.warn { "Alert #{event} to channel #{Api.clean(destination.name, 80).inspect} failed (#{message}); try #{attempt} of #{tries}" }
            sleep @backoff[attempt - 1]? || @backoff.last
          else
            Log.error { "Alert #{event} to channel #{Api.clean(destination.name, 80).inspect} (#{destination.kind.wire}) failed after #{attempt} #{attempt == 1 ? "try" : "tries"}: #{message}" }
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
        begin
          @mailer.call(to, Formatters.email_subject(event, alert), Formatters.email_body(event, alert))
        rescue ex : DeliveryFailed
          raise ex
        rescue ex
          # a mailer that fails in a way it did not describe is not trusted to succeed next time
          raise DeliveryFailed.new(ex.message.to_s, retry: false)
        end
        nil
      in .slack?
        post(destination, Formatters.slack_body(event, alert))
      in .pagerduty?
        post(destination, Formatters.pagerduty_body(destination, event, alert))
      in .webhook?
        body, headers = Formatters.webhook_request(destination, event, alert)
        post(destination, body, headers)
      end
    end

    private def post(destination : Destination, body : String, headers : HTTP::Headers = HTTP::Headers.new) : Int32
      headers["Content-Type"] = "application/json"
      headers["User-Agent"] = "JoobQUI-Alerts"
      @egress.post(destination.target || raise(ArgumentError.new("The channel has no URL")), body, headers)
    end

    # Takes the channel's URL, its token and its key out of a message, wherever they turned up.
    private def scrub(message : String, destination : Destination) : String
      Api.clean(destination.secrets.reduce(message) { |text, secret| text.gsub(secret, "[redacted]") }, 300)
    end

    # Each alert's event is sent once here (in memory) and once across instances (Redis `SET NX` on the alert id and event).
    # Redis being unreachable does not stop a notification. Every instance evaluates the rules itself and gives its own
    # alerts their own ids, so only the instance holding the "alerts" lease (`JoobQUI::Leaders`) sends: the others
    # skip `notify` altogether, and a new leader takes over within the lease's ttl if it dies. `JOOBQUI_ALERT_NOTIFICATIONS=off`
    # still keeps an instance out of the running entirely.
    private def first_time?(event : String, alert : JoobQPro::Alerting::Alert) : Bool
      key = "#{event}:#{alert.id}"
      @mutex.synchronize do
        return false if @seen.includes?(key)

        @seen << key
        @seen.shift if @seen.size > 2000
      end
      return true unless redis = @redis

      redis.set("joobqui:alerts:notified:#{key}", "1", ex: DEDUP_FOR, nx: true) == "OK"
    rescue ::Redis::Error
      true
    end
  end

  # Hands the alert manager's events to the dispatcher. The manager calls its handlers when an alert fires, resolves or
  # is acknowledged; only the first two leave the building.
  class AlertNotifier < JoobQPro::Alerting::AlertHandler
    # How many events the manager has handed over (specs wait on this).
    getter handled = Atomic(Int32).new(0)

    def initialize(@dispatcher : Dispatcher)
    end

    def on_alert_fired(alert : JoobQPro::Alerting::Alert)
      @dispatcher.notify("fired", alert)
      @handled.add(1)
    end

    def on_alert_resolved(alert : JoobQPro::Alerting::Alert)
      @dispatcher.notify("resolved", alert)
      @handled.add(1)
    end

    def on_alert_acknowledged(alert : JoobQPro::Alerting::Alert)
    end
  end
end
