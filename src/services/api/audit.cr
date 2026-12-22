module JoobQUI::Api
  # Text for a log line or an audit row. Invalid UTF-8 is replaced first (the pattern would raise on it), then control
  # characters (a NUL, a newline that forges a second log line, a terminal escape), line and paragraph separators,
  # bidirectional marks and overrides and zero-width characters are dropped, and it is cut to `max` characters.
  INVISIBLE = /[\p{Cc}\x{061C}\x{200B}-\x{200F}\x{2028}-\x{202E}\x{2060}\x{2066}-\x{2069}\x{FEFF}]/

  def self.clean(text : String, max : Int32) : String
    text.scrub.gsub(INVISIBLE, "")[0, max]
  end

  # The ` [JQ-720] https://azutoolkit.org/docs/joobqui/reference/error-codes#JQ-720` JoobQ Pro ends its exceptions' messages with
  # (` [JQ-720] https://joobq.io/errors/JQ-720` in joobq before 0.9.1: messages stored by older workers still carry it).
  PRO_CODE_SUFFIX = / \[JQ-\d+\] https:\/\/(?:joobq\.io\/errors\/|azutoolkit\.org\/docs\/joobqui\/reference\/error-codes#)JQ-\d+/

  # The message of an engine or Pro exception as the API has always worded it: without the Pro code and address, which
  # name Pro's codes, not the API's (its answers carry their own `jq_code`). Use it wherever such a message reaches a
  # body, an audit row, a stored value or a line shown to users, and before anything compares the end of the text or cuts it.
  def self.engine_message(ex : Exception) : String
    without_pro_code(ex.message.to_s)
  end

  # The same for text that was an exception's message and is kept as a string (`ArchiveFailure#message`).
  def self.without_pro_code(text : String) : String
    text.gsub(PRO_CODE_SUFFIX, "")
  end

  # What identifies a client for counting: an IPv4 address as it is, an IPv6 address as its /64 (a customer is handed a
  # whole /64, so counting single addresses would let one machine use as many as it likes).
  def self.client_network(client : String) : String
    return client unless client.includes?(':')

    head, gap, tail = client.partition("::")
    front = head.split(':', remove_empty: true)
    back = gap.empty? ? [] of String : tail.split(':', remove_empty: true)
    return client if front.size + back.size > 8 || !(front + back).all? { |group| group.size <= 4 && group.each_char.all?(&.hex?) }

    groups = front + ["0"] * (gap.empty? ? 0 : 8 - front.size - back.size) + back
    return client unless groups.size == 8

    "#{groups.first(4).map { |g| g.to_i(16).to_s(16) }.join(':')}::/64"
  end

  # An environment token (`JOOBQUI_API_TOKENS`) belongs to no account, so what it creates could not be revoked with
  # an account. It may therefore not create tokens or change users, unless it is an admin token and
  # `JOOBQUI_ALLOW_ENV_TOKEN_ADMIN=true` says that is wanted (the default is off).
  def self.refuse_env_token_admin(principal : Principal) : Nil
    return unless principal.env
    return if principal.role.admin? && ::JoobQUI::Settings::Live.value("JOOBQUI_ALLOW_ENV_TOKEN_ADMIN").try(&.strip.downcase) == "true"

    raise Forbidden.new("Tokens from JOOBQUI_API_TOKENS cannot create tokens or change users. Sign in as an admin, or set JOOBQUI_ALLOW_ENV_TOKEN_ADMIN=true for an admin environment token.", "env_token_admin")
  end

  # Account management (users, tokens, alert channels) needs a session that went through sign-in and, where required, the
  # second factor: a stored token of an admin never did, so a stolen one must not be able to mint more tokens or take over
  # accounts. An admin environment token that `JOOBQUI_ALLOW_ENV_TOKEN_ADMIN` allows is the one explicit exception.
  def self.require_admin_session(principal : Principal) : Nil
    refuse_env_token_admin(principal)
    return if principal.cookie || principal.env

    raise Forbidden.new("This needs a signed-in session in the console, not an API token.", "session_required")
  end

  # One thing somebody did, or tried to do. Never holds a request body, a password or a token: only who, what, where
  # and how it ended. `at` is unix milliseconds, like the other timestamps on the wire.
  @[JSON::Serializable::Options(emit_nulls: true)]
  record AuditEvent, id : Int64, at : Int64, actor : String, role : String, client : String, action : String,
    target : String, detail : String?, outcome : String, request_id : String do
    include JSON::Serializable
  end

  # What a request says about itself for the audit log; the handler fills the rest (who, from where, how it ended)
  # when the request is over. A request that says nothing is recorded as `METHOD /path`.
  class AuditNote
    property action : String
    property target : String
    property detail : String?
    # Set when the caller is not (yet) a principal, e.g. the name tried at sign-in.
    property actor : String?
    property role : Role?
    # True once the actor has proved who they are (a sign-in that worked); until then it is only a claim.
    property? verified = false
    # How it ended, for a request whose status does not say (a redirect that is a refusal). Otherwise the status decides.
    property outcome : String?

    def initialize(@action : String, @target : String = "", @detail : String? = nil, @actor : String? = nil, @role : Role? = nil)
    end
  end

  # `pending` marks the intent row written before an action that must not happen unrecorded; the action's own row follows.
  OUTCOMES = %w[success failure denied pending]

  # Which events to list. Times are unix milliseconds; `from` and `to` are both inclusive.
  record AuditFilter, actor : String? = nil, action : String? = nil, outcome : String? = nil, from : Int64? = nil, to : Int64? = nil

  # Where audit events go. Writing is append-only; the one way to remove events is retention (`purge`).
  abstract class AuditLog
    LOG = ::Log.for("joobqui.audit")

    abstract def write(event : AuditEvent) : Nil
    abstract def search(filter : AuditFilter, offset : Int32, limit : Int32) : Array(AuditEvent)
    # Deletes the events older than `before`; says how many.
    abstract def purge(before : Time) : Int64
    # The kept events with an id above `cursor`, oldest first, at most `limit` (`limit >= 0`; a negative one reads
    # nothing).
    abstract def after(cursor : Int64, limit : Int32) : Array(AuditEvent)
    # The greatest id kept, 0 when there is none (after a purge or trim it can be below the greatest ever written).
    abstract def newest_id : Int64

    # The widths of the columns (`audit_events`); what is longer is cut, never refused.
    def self.sanitize(event : AuditEvent) : AuditEvent
      AuditEvent.new(event.id, event.at, Api.clean(event.actor, 255), Api.clean(event.role, 20), Api.clean(event.client, 64), Api.clean(event.action, 100),
        Api.clean(event.target, 500), event.detail.try { |text| Api.clean(text, 255) }, Api.clean(event.outcome, 20), Api.clean(event.request_id, 64))
    end

    # Writes an event and never raises: an audit log that cannot be written is logged loudly, and the request
    # it describes carries on.
    def record(event : AuditEvent) : Nil
      write(AuditLog.sanitize(event))
    rescue ex
      LOG.error(exception: ex) { "AUDIT EVENT LOST: could not write #{Api.clean(event.action, 100)} by #{Api.clean(event.actor, 100)} (#{Api.clean(event.outcome, 20)}, request #{Api.clean(event.request_id, 64)})" }
    end

    # An event happening now.
    def record(actor : String, role : String, client : String, action : String, target : String = "", detail : String? = nil,
               outcome : String = "success", request_id : String = "") : Nil
      record(AuditEvent.new(0_i64, Time.utc.to_unix_ms, actor, role, client, action, target, detail, outcome, request_id))
    end
  end

  # Drops everything: where nothing has been configured.
  class NoAuditLog < AuditLog
    def write(event : AuditEvent) : Nil
    end

    def search(filter : AuditFilter, offset : Int32, limit : Int32) : Array(AuditEvent)
      [] of AuditEvent
    end

    def purge(before : Time) : Int64
      0_i64
    end

    # Nothing is kept, so nothing follows any cursor.
    def after(cursor : Int64, limit : Int32) : Array(AuditEvent)
      [] of AuditEvent
    end

    # Nothing is kept: always 0.
    def newest_id : Int64
      0_i64
    end
  end

  # Keeps events in memory, newest last; for specs.
  class MemoryAuditLog < AuditLog
    getter events = [] of AuditEvent
    property fail = false
    @next = 0_i64

    def write(event : AuditEvent) : Nil
      raise "audit store down" if @fail

      @next += 1
      @events << AuditEvent.new(@next, event.at, event.actor, event.role, event.client, event.action, event.target, event.detail, event.outcome, event.request_id)
    end

    def search(filter : AuditFilter, offset : Int32, limit : Int32) : Array(AuditEvent)
      @events.select { |e| matches?(e, filter) }.reverse.skip(offset).first(limit)
    end

    def purge(before : Time) : Int64
      kept = @events.reject { |e| e.at < before.to_unix_ms }
      (@events.size - kept.size).to_i64.tap { @events = kept }
    end

    # The events with an id above `cursor`, oldest first, at most `limit` (a negative limit reads nothing).
    def after(cursor : Int64, limit : Int32) : Array(AuditEvent)
      @events.select { |e| e.id > cursor }.first(limit.clamp(0, Int32::MAX))
    end

    # The greatest id kept, 0 when there is none.
    def newest_id : Int64
      @events.last?.try(&.id) || 0_i64
    end

    private def matches?(e : AuditEvent, f : AuditFilter) : Bool
      (f.actor.nil? || e.actor.downcase.includes?(f.actor.not_nil!.downcase)) &&
        (f.action.nil? || e.action.downcase.includes?(f.action.not_nil!.downcase)) &&
        (f.outcome.nil? || e.outcome == f.outcome) &&
        (f.from.nil? || e.at >= f.from.not_nil!) && (f.to.nil? || e.at <= f.to.not_nil!)
    end
  end

  # The audit log as a CSV file. A cell that starts with =, +, - or @ is read as a formula by spreadsheets, and the
  # actor and target come from callers, so such cells are defused with a leading quote.
  module AuditCsv
    HEADER = %w[id time actor role client action target detail outcome request_id]

    def self.render(events : Array(AuditEvent)) : String
      CSV.build do |csv|
        csv.row HEADER
        events.each do |e|
          csv.row e.id, Time.unix_ms(e.at).to_utc.to_rfc3339, *{e.actor, e.role, e.client, e.action, e.target, e.detail.to_s, e.outcome, e.request_id}.map { |cell| safe(cell) }
        end
      end
    end

    def self.safe(cell : String) : String
      Csv.neutralize(cell)
    end
  end

  # How many events a stranger (a call with no sign-in behind it) may add to the log.
  abstract class AuditThrottle
    LIMIT  = 20
    WINDOW = 1.minute

    enum Verdict
      Allow
      # The first one past the limit in a window: say so once.
      Over
      Drop
    end

    abstract def admit(client : String) : Verdict
  end

  class OpenAuditThrottle < AuditThrottle
    def admit(client : String) : Verdict
      Verdict::Allow
    end
  end

  # One atomic counter per client network (an IPv4 address, or an IPv6 /64) and minute in Redis. Fails open: if Redis
  # cannot answer, the event is let through, because losing the record matters more than the cap and the requests that
  # reach this point mostly depend on Redis anyway. During a Redis outage the cap is therefore off.
  class RedisAuditThrottle < AuditThrottle
    COUNT = <<-LUA
      local n = redis.call('INCR', KEYS[1])
      if n == 1 then redis.call('PEXPIRE', KEYS[1], ARGV[1]) end
      return n
      LUA

    def initialize(@redis : ::Redis::PooledClient)
    end

    def admit(client : String) : Verdict
      count = @redis.eval(COUNT, ["joobqui:audit-rate:#{Api.client_network(client)}"], [WINDOW.total_milliseconds.to_i.to_s]).as(Int64)
      count <= LIMIT ? Verdict::Allow : (count == LIMIT + 1 ? Verdict::Over : Verdict::Drop)
    rescue ex : ::Redis::Error
      Verdict::Allow
    end
  end
end
