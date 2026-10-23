require "csv"
require "json"
require "log"

module JoobQUI::Api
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

    def initialize(@action : String, @target : String = "", @detail : String? = nil, @actor : String? = nil, @role : Role? = nil)
    end
  end

  OUTCOMES = %w[success failure denied]

  # Which events to list. Times are unix milliseconds; `from` and `to` are both inclusive.
  record AuditFilter, actor : String? = nil, action : String? = nil, outcome : String? = nil, from : Int64? = nil, to : Int64? = nil

  # Where audit events go. Writing is append-only; the one way to remove events is retention (`purge`).
  abstract class AuditLog
    LOG = ::Log.for("joobqui.audit")

    abstract def write(event : AuditEvent) : Nil
    abstract def search(filter : AuditFilter, offset : Int32, limit : Int32) : Array(AuditEvent)
    # Deletes the events older than `before`; says how many.
    abstract def purge(before : Time) : Int64

    # Writes an event and never raises: an audit log that cannot be written is logged loudly, and the request
    # it describes carries on.
    def record(event : AuditEvent) : Nil
      write(event)
    rescue ex
      LOG.error(exception: ex) { "AUDIT EVENT LOST: could not write #{event.action} by #{event.actor} (#{event.outcome}, request #{event.request_id})" }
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
          csv.row e.id, Time.unix_ms(e.at).to_utc.to_rfc3339, safe(e.actor), e.role, e.client, e.action, safe(e.target), safe(e.detail.to_s), e.outcome, e.request_id
        end
      end
    end

    def self.safe(cell : String) : String
      cell.starts_with?(/[=+\-@\t\r]/) ? "'#{cell}" : cell
    end
  end
end
