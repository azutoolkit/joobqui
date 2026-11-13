module JoobQUI::Api
  # Streaming the audit log to a SIEM: how a batch is written and where it must stop.
  module Siem
    # A PostgreSQL sequence id can commit after a higher one, so a gap is trusted only once its next row is this old.
    SETTLE = 10.seconds

    # The prefix of `events` (ascending by id, read after `cursor`) that is safe to send. Every row is judged: the first
    # against `cursor + 1`, each later one against the previous id + 1. The prefix stops before the first row that
    # follows a gap while that row is younger than `settle` (the missing id may still commit); a gap before an older
    # row is a purged or rolled-back id and is passed. An empty prefix means: send nothing and keep the cursor.
    def self.cut(events : Array(AuditEvent), cursor : Int64, now : Time, settle : Time::Span = SETTLE) : Array(AuditEvent)
      stop = events.each_index.find do |i|
        expected = i == 0 ? cursor + 1 : events[i - 1].id + 1
        events[i].id != expected && now - Time.unix_ms(events[i].at) < settle
      end
      stop ? events[0, stop] : events
    end

    # One JSON object per line: the export's fields plus `time` and `source`; JSON escaping keeps each event on its line.
    module Ndjson
      # Depends on `AuditEvent#to_json` writing a non-empty JSON object that ends in `}` (the 10-field event does):
      # `io.back(1)` drops that brace to append the two fields.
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
