module JoobQUI
  # Redis-backed audit log (`joobqui:audit:events`) used when `DATABASE_URL` is omitted so `joobqui-selfhosted`
  # can run as a single container against the customer's existing Redis.
  class RedisAuditStore < Api::AuditLog
    SEQ_KEY     = "joobqui:audit:seq"
    EVENTS_KEY  = "joobqui:audit:events"
    MAX_ENTRIES = 10_000

    def initialize(@redis : -> ::Redis::PooledClient = -> { JoobQ::RedisStore.instance.redis }, @max_entries : Int32 = MAX_ENTRIES)
    end

    def write(event : Api::AuditEvent) : Nil
      r = @redis.call
      id = r.incr(SEQ_KEY).to_i64
      stored = Api::AuditEvent.new(
        id,
        event.at,
        cut(event.actor, 255),
        cut(event.role, 20),
        cut(event.client, 64),
        cut(event.action, 100),
        cut(event.target, 500),
        event.detail.try { |text| cut(text, 255) },
        cut(event.outcome, 20),
        cut(event.request_id, 64)
      )
      r.lpush(EVENTS_KEY, stored.to_json)
      r.ltrim(EVENTS_KEY, 0, @max_entries - 1)
    end

    def search(filter : Api::AuditFilter, offset : Int32, limit : Int32) : Array(Api::AuditEvent)
      stored.select { |ev| matches?(ev, filter) }.skip(offset).first(limit)
    end

    # The kept events with an id above `cursor`, oldest first, at most `limit`.
    def after(cursor : Int64, limit : Int32) : Array(Api::AuditEvent)
      stored.select { |ev| ev.id > cursor }.reverse!.first(limit)
    end

    # The id of the newest kept event (the head of the list), 0 when there is none.
    def newest_id : Int64
      @redis.call.lindex(EVENTS_KEY, 0).try { |entry| Api::AuditEvent.from_json(entry.to_s).id } || 0_i64
    rescue JSON::ParseException
      0_i64
    end

    def purge(before : Time) : Int64
      r = @redis.call
      cutoff = before.to_utc.to_unix_ms
      raw = r.lrange(EVENTS_KEY, 0, -1)
      return 0_i64 if raw.empty?

      kept = [] of String
      removed = 0_i64
      raw.each do |entry|
        ev = Api::AuditEvent.from_json(entry.to_s)
        if ev.at < cutoff
          removed += 1
        else
          kept << entry.to_s
        end
      rescue JSON::ParseException
        removed += 1
      end

      if removed > 0
        r.multi do |tx|
          tx.del(EVENTS_KEY)
          kept.reverse_each { |item| tx.lpush(EVENTS_KEY, item) }
        end
      end
      removed
    end

    # Every kept event, newest first; an entry that is not an event is skipped.
    private def stored : Array(Api::AuditEvent)
      raw = @redis.call.lrange(EVENTS_KEY, 0, -1)
      events = Array(Api::AuditEvent).new(raw.size)
      raw.each do |entry|
        events << Api::AuditEvent.from_json(entry.to_s)
      rescue JSON::ParseException
      end
      events
    end

    private def matches?(e : Api::AuditEvent, f : Api::AuditFilter) : Bool
      (f.actor.nil? || e.actor.downcase.includes?(f.actor.not_nil!.downcase)) &&
        (f.action.nil? || e.action.downcase.includes?(f.action.not_nil!.downcase)) &&
        (f.outcome.nil? || e.outcome == f.outcome) &&
        (f.from.nil? || e.at >= f.from.not_nil!) &&
        (f.to.nil? || e.at <= f.to.not_nil!)
    end

    private def cut(text : String, size : Int32) : String
      text.size > size ? text[0, size] : text
    end
  end
end
