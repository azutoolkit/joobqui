require "csv"
require "json"
require "log"

module JoobQUI::Api
  # Text for a log line or an audit row: control characters (a NUL, a newline that forges a second log line, a
  # terminal escape) and bidirectional overrides are dropped, and it is cut to `max` characters.
  def self.clean(text : String, max : Int32) : String
    text.gsub(/[\p{Cc}\x{200E}\x{200F}\x{202A}-\x{202E}\x{2066}-\x{2069}]/, "").scrub[0, max]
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
      cell.starts_with?(/[=+\-@\t\r]/) ? "'#{cell}" : cell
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

  # One atomic counter per client and minute in Redis. If Redis cannot say, the event is let through: the log matters
  # more than the cap, and the request already depends on Redis elsewhere.
  class RedisAuditThrottle < AuditThrottle
    COUNT = <<-LUA
      local n = redis.call('INCR', KEYS[1])
      if n == 1 then redis.call('PEXPIRE', KEYS[1], ARGV[1]) end
      return n
      LUA

    def initialize(@redis : Redis::PooledClient)
    end

    def admit(client : String) : Verdict
      count = @redis.eval(COUNT, ["joobqui:audit-rate:#{client}"], [WINDOW.total_milliseconds.to_i.to_s]).as(Int64)
      count <= LIMIT ? Verdict::Allow : (count == LIMIT + 1 ? Verdict::Over : Verdict::Drop)
    rescue ex : Redis::Error
      Verdict::Allow
    end
  end
end
