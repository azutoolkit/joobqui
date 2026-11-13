module JoobQUI::Api
  # Streaming the audit log to a SIEM: how a batch is written and where it must stop.
  module Siem
    # A PostgreSQL sequence id can commit after a higher one, so a gap is trusted only once its next row is this old.
    SETTLE = 10.seconds

    # The prefix of `events` (ascending by id) that is safe to send: it stops before the first young row after a gap,
    # whose missing id may still commit; a gap before an older row is a purged or rolled-back id and is passed.
    def self.cut(events : Array(AuditEvent), now : Time, settle : Time::Span = SETTLE) : Array(AuditEvent)
      stop = (1...events.size).find do |i|
        events[i].id != events[i - 1].id + 1 && now - Time.unix_ms(events[i].at) < settle
      end
      stop ? events[0, stop] : events
    end

    # One JSON object per line: the export's fields plus `time` and `source`; JSON escaping keeps each event on its line.
    module Ndjson
      def self.render(events : Array(AuditEvent)) : String
        String.build do |io|
          events.each do |e|
            e.to_json(io)
            io.back(1) # reopen the event's object to add the two fields a SIEM expects
            io << %(,"time":) << Time.unix_ms(e.at).to_utc.to_rfc3339.to_json << %(,"source":"joobqui"}\n)
          end
        end
      end
    end
  end
end
