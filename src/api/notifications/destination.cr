module JoobQUI::Api::Notifications
  enum Kind
    Email
    Slack     # an incoming-webhook URL (Slack, Mattermost and others that take `{"text": ...}`)
    Pagerduty # the Events API v2: the URL defaults to PagerDuty's, the secret is the integration (routing) key
    Webhook   # JSON with an HMAC signature when a secret is set

    def wire : String
      to_s.downcase
    end

    def self.from_wire?(text : String?) : Kind?
      text.try { |name| parse?(name.strip) }
    end

    def url_based? : Bool
      !email?
    end
  end

  PAGERDUTY_URL = "https://events.pagerduty.com/v2/enqueue"

  # Where alerts go. `url` and `secret` are credentials: they are kept sealed, sent to the destination, and never put in
  # an API answer or a log line (`Views::Channel` is what leaves the server).
  class Destination
    property id : Int64?
    property name : String
    property kind : Kind
    property? enabled : Bool
    property min_severity : JoobQPro::Alerting::AlertSeverity
    property email : String?
    property url : String?
    property secret : String?
    # Columns ("url", "secret") a store could not open when it read the channel (the sealing key changed). They read as nil,
    # and a save that does not supply a new value leaves them as they are instead of erasing them.
    property lost : Array(String) = [] of String

    def initialize(@name, @kind, @enabled = true, @min_severity = JoobQPro::Alerting::AlertSeverity::Info,
                   @email = nil, @url = nil, @secret = nil, @id = nil)
    end

    # Never prints the URL or the key, wherever an object like this ends up (a log line, an exception, a debugger).
    def to_s(io : IO) : Nil
      io << "#<Destination #" << id << ' ' << name.inspect << ' ' << kind.wire << '>'
    end

    def inspect(io : IO) : Nil
      to_s(io)
    end

    # The URL a send goes to.
    def target : String?
      url || (kind.pagerduty? ? PAGERDUTY_URL : nil)
    end

    def wants?(severity : JoobQPro::Alerting::AlertSeverity) : Bool
      enabled? && severity >= min_severity
    end

    # Text to take out of anything that is logged or returned: the URL, its path (which is where the token sits) and the secret.
    def secrets : Array(String)
      list = [] of String
      {url, secret}.each { |value| list << value if value && !value.empty? }
      url.try do |text|
        path = URI.parse(text).request_target
        list << path if path.size > 1
      rescue URI::Error
      end
      list
    end
  end

  # Where channels are kept. The database store is in the app; this one is for tests and tools.
  abstract class ChannelStore
    abstract def all : Array(Destination)
    abstract def find(id : Int64) : Destination?
    abstract def create(destination : Destination) : Destination
    abstract def update(destination : Destination) : Destination
    abstract def delete(id : Int64) : Bool
  end

  class MemoryChannelStore < ChannelStore
    def initialize
      @items = [] of Destination
      @next = 1_i64
    end

    def all : Array(Destination)
      @items.map { |d| copy(d) }
    end

    def find(id : Int64) : Destination?
      @items.find { |d| d.id == id }.try { |d| copy(d) }
    end

    def create(destination : Destination) : Destination
      raise Conflict.new("A channel named #{destination.name.inspect} already exists") if @items.any? { |d| d.name.downcase == destination.name.downcase }

      stored = copy(destination)
      stored.id = @next
      @next += 1
      @items << stored
      copy(stored)
    end

    def update(destination : Destination) : Destination
      index = @items.index { |d| d.id == destination.id } || raise NotFound.new("No such channel")
      raise Conflict.new("A channel named #{destination.name.inspect} already exists") if @items.any? { |d| d.id != destination.id && d.name.downcase == destination.name.downcase }

      @items[index] = copy(destination)
      copy(destination)
    end

    def delete(id : Int64) : Bool
      before = @items.size
      @items.reject! { |d| d.id == id }
      @items.size < before
    end

    private def copy(d : Destination) : Destination
      Destination.new(d.name, d.kind, d.enabled?, d.min_severity, d.email, d.url, d.secret, d.id)
    end
  end
end
