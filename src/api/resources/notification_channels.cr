module JoobQUI::Api::Resources
  # Where alerts are sent: email, Slack-compatible and PagerDuty webhooks, and plain signed webhooks. Admins only, for
  # reading too, because a channel is a credential. Answers never contain a URL or key: `url_host` says where a channel
  # points and `has_secret` whether a key is set. Sending a field leaves it as it was when it is left out of an update.
  class NotificationChannels
    MAX_CHANNELS = 50
    EMAIL        = /\A[^\s@<>,;"'\\]+@[^\s@<>,;"'\\]+\.[^\s@<>,;"'\\]+\z/

    TEST_EVERY = 5 # seconds between test sends to one channel

    def initialize(@store : Notifications::ChannelStore, @dispatcher : Notifications::Dispatcher, @redis : ::Redis::PooledClient? = nil)
    end

    def routes(router : Router) : Nil
      admin = Role::Admin
      router.get("/notification-channels", role: admin, summary: "List the notification channels") { |req| Endpoint.serve(Endpoints::NotificationChannels::ListEndpoint.new(self), req) }
      router.post("/notification-channels", role: admin, summary: "Create a notification channel") { |req| Endpoint.serve(Endpoints::NotificationChannels::CreateEndpoint.new(self), req) }
      router.get("/notification-channels/:id", role: admin, summary: "Show one notification channel") { |req| Endpoint.serve(Endpoints::NotificationChannels::ShowEndpoint.new(self), req) }
      router.put("/notification-channels/:id", role: admin, summary: "Change a notification channel") { |req| Endpoint.serve(Endpoints::NotificationChannels::UpdateEndpoint.new(self), req) }
      router.delete("/notification-channels/:id", role: admin, summary: "Delete a notification channel") { |req| Endpoint.serve(Endpoints::NotificationChannels::DeleteEndpoint.new(self), req) }
      router.post("/notification-channels/:id/test", role: admin, summary: "Send a test notification through a channel") { |req| Endpoint.serve(Endpoints::NotificationChannels::TestEndpoint.new(self), req) }
    end

    def all : Array(Views::Channel)
      @store.all.map { |d| Views::Channel.from(d) }
    end

    # Refuses a new channel when the limit is reached.
    def room! : Nil
      raise Conflict.new("There are already #{MAX_CHANNELS} channels; delete some first.") if @store.all.size >= MAX_CHANNELS
    end

    def find(id : String) : Notifications::Destination
      found = id.to_i64?.try { |number| @store.find(number) }
      found || raise NotFound.new("No such channel")
    end

    def create(req : Request, body : Hash(String, JSON::Any)) : Views::Channel
      # The intent row is written before anything is stored; it names the channel and its kind, never a URL or key.
      req.audit("channel.create", Api.clean(body["name"]?.try(&.as_s?) || "", 80), body["kind"]?.try(&.as_s?).try { |k| Api.clean(k, 20) }, critical: true)
      kind = Notifications::Kind.from_wire?(string(body, "kind")) || raise Invalid.new("kind must be email, slack, pagerduty or webhook")
      destination = Notifications::Destination.new(string(body, "name"), kind)
      Views::Channel.from(@store.create(apply(destination, body, creating: true)))
    end

    def update(req : Request, destination : Notifications::Destination, body : Hash(String, JSON::Any)) : Views::Channel
      # Which fields change, not their values: a URL or key must not reach the audit log.
      changed = %w[name enabled min_severity email url secret].select { |field| body.has_key?(field) }
      req.audit("channel.update", Api.clean(destination.name, 80), changed.empty? ? nil : "fields: #{changed.join(", ")}", critical: true)
      Views::Channel.from(@store.update(apply(destination, body, creating: false)))
    end

    def delete(req : Request, destination : Notifications::Destination) : Nil
      req.audit("channel.delete", Api.clean(destination.name, 80), critical: true)
      @store.delete(destination.id || 0_i64)
    end

    # A test send reaches a real destination (and costs a mail or a page), so a channel is tested once every few seconds.
    def test(req : Request, destination : Notifications::Destination) : Views::ChannelTest
      req.audit("channel.test", Api.clean(destination.name, 80))
      if redis = @redis
        begin
          raise TooManyRequests.new(TEST_EVERY) unless redis.set("joobqui:alerts:test:#{destination.id}", "1", ex: TEST_EVERY, nx: true) == "OK"
        rescue ::Redis::Error
          # without Redis there is nothing to count with; the send goes ahead
        end
      end
      result = @dispatcher.test(destination)
      Views::ChannelTest.new(result.ok, result.attempts, result.status, result.error)
    end

    private def string(body : Hash(String, JSON::Any), field : String) : String
      body[field]?.try(&.as_s?).presence || raise Invalid.new("#{field} is required")
    end

    # The destination with the body's fields applied and checked.
    private def apply(destination : Notifications::Destination, body : Hash(String, JSON::Any), creating : Bool) : Notifications::Destination
      if (kind = body["kind"]?.try(&.as_s?)) && Notifications::Kind.from_wire?(kind) != destination.kind
        raise Invalid.new("A channel's kind cannot change; make a new channel.")
      end

      body["name"]?.try { |v| destination.name = text(v, "name") }
      raise Invalid.new("name must not contain control characters, line breaks or invisible characters") if destination.name.matches?(Api::INVISIBLE)
      raise Invalid.new("name must be 1 to 80 characters") unless destination.name.strip.size.in?(1..80)
      destination.name = destination.name.strip

      body["enabled"]?.try do |v|
        enabled = v.as_bool?
        raise Invalid.new("enabled must be true or false") if enabled.nil?

        destination.enabled = enabled
      end
      body["min_severity"]?.try do |v|
        destination.min_severity = JoobQPro::Alerting::AlertSeverity.parse?(v.as_s? || "") || raise Invalid.new("min_severity must be info, warning, error or critical")
      end

      if destination.kind.email?
        body["email"]?.try { |v| destination.email = text(v, "email") }
        address = destination.email || raise Invalid.new("email is required for an email channel")
        raise Invalid.new("email is not a valid address") unless address.size <= 254 && EMAIL.matches?(address)
      else
        body["email"]?.try { |v| raise Invalid.new("email applies to email channels only") unless v.raw.nil? }
        changed = body.has_key?("url")
        body["url"]?.try do |v|
          destination.url = text(v, "url")
          destination.lost.delete("url")
        end
        body["secret"]?.try do |v|
          destination.secret = v.raw.nil? ? nil : text(v, "secret")
          destination.lost.delete("secret")
        end
        check_url(destination) if changed || creating
        raise Invalid.new("secret is required: it is the PagerDuty integration key") if destination.kind.pagerduty? && destination.secret.to_s.empty?
      end
      destination
    end

    private def check_url(destination : Notifications::Destination) : Nil
      target = destination.target || raise Invalid.new("url is required")
      @dispatcher.egress.check(target)
    rescue ex : Notifications::Refused
      raise Invalid.new("url: #{ex.message}")
    end

    private def text(value : JSON::Any, field : String) : String
      value.as_s?.try(&.strip).presence || raise Invalid.new("#{field} must be a non-empty string")
    end
  end
end
