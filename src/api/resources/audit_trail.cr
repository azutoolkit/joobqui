module JoobQUI::Api::Resources
  # The audit log, for admins: a filtered, paged list, or the whole selection as a CSV or JSON file
  # (`?format=csv|json`, at most `MAX_EXPORT` events, newest first). Reading it is itself recorded when exported.
  class AuditTrail
    MAX_EXPORT =                  10_000
    MAX_TIME   = 253_402_300_799_999_i64 # the end of year 9999, in unix milliseconds

    def initialize(@log : AuditLog)
    end

    def routes(router : Router) : Nil
      router.get("/audit", role: Role::Admin, summary: "Search the audit log, or download the selection", returns: OpenApi.of(Views::Page(AuditEvent)),
        description: "With format=csv or json the answer is a file of at most #{MAX_EXPORT} events, and the export is itself audited.",
        query: {"actor" => "Part of the actor", "action" => "Part of the action", "outcome" => "success, failure, denied or pending",
                "from" => "Unix ms, RFC 3339 or YYYY-MM-DD", "to" => "Unix ms, RFC 3339 or YYYY-MM-DD", "format" => "csv or json for a file",
                "cursor" => "From the previous page's next_cursor", "limit" => "Page size"}) { |req| Endpoint.serve(Endpoints::AuditTrail::ListEndpoint.new(self), req) }
    end

    def page(filter : AuditFilter, offset : Int32, limit : Int32) : Views::Page(AuditEvent)
      Cursor.page(offset, limit, ->(from : Int32, count : Int32) { @log.search(filter, from, count) })
    end

    # The selection as a file; the export is itself recorded.
    def export(req : Request, filter : AuditFilter, format : String) : {String, String, String}
      events = @log.search(filter, 0, MAX_EXPORT)
      who = req.principal
      @log.record(who.name, who.role.wire, req.client, "audit.export", format, "#{events.size} events", "success", req.context.response.headers["X-Request-Id"]? || "")
      name = "audit-#{Time.utc.to_s("%Y%m%d-%H%M%S")}.#{format}"
      return {AuditCsv.render(events), "text/csv; charset=utf-8", name} if format == "csv"

      document = {items: events}.to_json
      {document, "application/json", name}
    end

    def filter(req : Request) : AuditFilter
      outcome = req.text("outcome")
      raise Invalid.new("outcome must be one of #{OUTCOMES.join(", ")}") if outcome && !OUTCOMES.includes?(outcome)

      AuditFilter.new(req.text("actor"), req.text("action"), outcome, time(req, "from"), time(req, "to", end_of_day: true))
    end

    # A time given as unix milliseconds, an RFC 3339 time or a date (`2026-10-23`; as an upper bound it covers that whole day).
    private def time(req : Request, name : String, end_of_day : Bool = false) : Int64?
      text = req.text(name) || return
      if millis = text.to_i64?
        raise Invalid.new("#{name} is out of range") unless millis.in?(0_i64..MAX_TIME)
        return millis
      end

      begin
        Time.parse_rfc3339(text).to_unix_ms
      rescue Time::Format::Error
        date = Time.parse(text, "%F", Time::Location::UTC)
        (end_of_day ? date + 1.day - 1.millisecond : date).to_unix_ms
      end
    rescue Time::Format::Error
      raise Invalid.new("#{name} must be a time (unix milliseconds, RFC 3339 or YYYY-MM-DD)")
    end
  end
end
