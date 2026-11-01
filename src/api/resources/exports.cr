module JoobQUI::Api::Resources
  # Queues and dead letters as a file, `format=csv` (the default) or `format=json`. A dead-letter export holds
  # at most `MAX_ROWS` entries, newest first; `X-Export-Truncated: true` (and `truncated` in JSON) says there were more.
  class Exports
    MAX_ROWS         =     10_000
    MAX_BYTES        = 10_000_000
    ERROR_CELL_CHARS =      2_000
    CHUNK            =        200

    QUEUE_COLUMNS = %w[name size processing dead workers_total workers_running concurrency paused throughput
      throttle_limit throttle_period_ms]
    DEAD_COLUMNS = %w[jid queue failed_at failed_at_iso error redrivable retries max_retries]

    # A file to download: `truncated` is also sent as `X-Export-Truncated`.
    record Export, filename : String, content_type : String, body : String, truncated : Bool

    def initialize(@queues : -> Array(Views::Queue), @dead : JoobQ::DeadLetterQueue, @catalog : QueueCatalog)
    end

    def routes(router : Router) : Nil
      router.get("/export/queues", summary: "Download the queue list as CSV or JSON", description: "Answers a file (text/csv by default).", query: {"format" => "csv or json"}) { |req| Endpoint.serve(Endpoints::Exports::QueuesEndpoint.new(self), req) }
      router.get("/export/dlq", summary: "Download the dead letters as CSV or JSON", description: "Answers a file (text/csv by default); X-Export-Truncated: true says there were more than the cap.",
        query: {"format" => "csv or json", "queue" => "Only this queue"}) { |req| Endpoint.serve(Endpoints::Exports::DeadLettersEndpoint.new(self), req) }
    end

    def queues(format : String) : Export
      items = @queues.call
      return file("queues", format, {items: items}.to_json, false) if format == "json"

      rows = items.map do |q|
        [q.name, q.size, q.processing, q.dead, q.workers_total, q.workers_running, q.concurrency, q.paused, q.throughput,
         q.throttle.try(&.limit), q.throttle.try(&.period_ms)] of Csv::Cell
      end
      file("queues", format, Csv.build(QUEUE_COLUMNS, rows), false)
    end

    def known!(queue : String?) : Nil
      raise NotFound.new("Queue #{queue.inspect} does not exist") if queue && !@catalog.includes?(queue)
    end

    def dead_letters(format : String, queue : String?, limit : Int32) : Export
      # Read in chunks and stop once what was read is more than a file can hold, instead of loading `MAX_ROWS` whole entries.
      entries = [] of JoobQ::DeadLetterQueue::Entry
      read = 0
      cut = false
      loop do
        chunk = @dead.page(entries.size, Math.min(CHUNK, limit + 1 - entries.size), queue)
        chunk.each { |entry| read += entry.job.to_json.bytesize + (entry.error || "").bytesize + 200 }
        entries.concat(chunk)
        break if chunk.size < CHUNK || entries.size > limit
        # Enough was read to fill a file; whether more follows is not looked at, so the answer says it may.
        (cut = true; break) if read > MAX_BYTES
      end
      truncated = entries.size > limit || cut
      entries = entries.first(limit)

      if format == "json"
        # Also capped by size: rows can carry payloads of any length.
        bytes = 0
        items = [] of String
        entries.each do |entry|
          json = Views::DeadLetter.from(entry).to_json
          (truncated = true; break) if bytes + json.bytesize > MAX_BYTES

          bytes += json.bytesize + 1
          items << json
        end
        return file("dead-letters", format, %({"items":[#{items.join(',')}],"truncated":#{truncated}}), truncated)
      end

      # No payloads in a spreadsheet: they can be large and are the likeliest place for secrets.
      lines = [Csv.row(DEAD_COLUMNS.map(&.as(Csv::Cell)))]
      bytes = lines[0].bytesize
      entries.each do |e|
        error = JobPayload.redact_text(e.error).try { |text| text.size > ERROR_CELL_CHARS ? "#{text[0, ERROR_CELL_CHARS]}…" : text }
        line = Csv.row([e.jid, e.queue, e.failed_at, Time.unix_ms(e.failed_at).to_utc.to_rfc3339, error, e.redrivable?,
                        e.job["retries"]?.try(&.as_i?), e.job["max_retries"]?.try(&.as_i?)] of Csv::Cell)
        (truncated = true; break) if bytes + line.bytesize + 2 > MAX_BYTES

        bytes += line.bytesize + 2
        lines << line
      end
      file("dead-letters", format, lines.join("\r\n") + "\r\n", truncated)
    end

    def format(text : String?) : String
      format = text || "csv"
      raise Invalid.new("format must be csv or json") unless {"csv", "json"}.includes?(format)

      format
    end

    private def file(name : String, format : String, body : String, truncated : Bool) : Export
      stamp = Time.utc.to_s("%Y%m%dT%H%M%SZ")
      type = format == "csv" ? "text/csv; charset=utf-8" : "application/json"
      Export.new("joobqui-#{name}-#{stamp}.#{format}", type, body, truncated)
    end
  end
end
