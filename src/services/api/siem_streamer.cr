require "digest/sha256"

module JoobQUI::Api::Siem
  # One delivery pass at a time: sends the audit rows after the cursor to the SIEM and moves the cursor, at least once.
  # The cursor is `<fingerprint>:<id>`, the fingerprint naming the destination without holding its URL.
  class Streamer
    LOG        = ::Log.for("joobqui.siem")
    CURSOR_KEY = "joobqui:siem:cursor"
    LEASE_KEY  = "joobqui:lease:siem"
    DROPPED    = "joobqui:siem:dropped"
    STATS      = "joobqui:siem:stats"
    BATCH      =       500
    MAX_BYTES  = 1_048_576

    # KEYS: cursor, lease, dropped. ARGV: owner, fingerprint, id, mode, oldest kept id (0: nothing dropped). Moves only
    # while the lease holds the owner: `move` forward under the same fingerprint, `prime` when the cursor is absent or
    # names another destination, `force` always (a cursor that is ahead of the log or unreadable). A move with an oldest
    # id adds the rows it skips that still exist, `id - max(cursor, oldest - 1)`, to `dropped`. Returns 0 when it did
    # not move, else 1 + the count added.
    ADVANCE = <<-LUA
      if redis.call('GET', KEYS[2]) ~= ARGV[1] then return 0 end
      local current = redis.call('GET', KEYS[1])
      local fp, id = nil, nil
      if current then fp, id = string.match(current, '^(%x+):(%d+)$') end
      if ARGV[4] == 'prime' then
        if fp == ARGV[2] then return 0 end
      elseif ARGV[4] ~= 'force' then
        if fp ~= ARGV[2] or tonumber(ARGV[3]) <= tonumber(id) then return 0 end
      end
      redis.call('SET', KEYS[1], ARGV[2] .. ':' .. ARGV[3])
      local dropped = 0
      if tonumber(ARGV[5]) > 0 then
        dropped = tonumber(ARGV[3]) - math.max(tonumber(id), tonumber(ARGV[5]) - 1)
        if dropped > 0 then redis.call('INCRBY', KEYS[3], dropped) else dropped = 0 end
      end
      return 1 + dropped
      LUA

    alias Config = -> NamedTuple(url: String?, token: String?)

    @config : Config

    # Why the last pass failed: :retryable (5xx, 408, 429, network), :permanent (refused, other 4xx, untrusted TLS),
    # nil when it did not fail.
    getter last_failure : Symbol?

    # `config` gives the URL and token now (a setting can change between passes); either may be absent.
    def initialize(@audit : AuditLog, @redis : ::Redis::PooledClient, @egress : Notifications::Egress,
                   config : -> T, @clock : -> Time, @owner : String, @max_backlog : -> Int32 = -> { 100_000 }) forall T
      @config = -> { c = config.call; {url: c[:url].as(String?), token: c[:token].as(String?)} }
    end

    def self.fingerprint(url : String) : String
      Digest::SHA256.hexdigest(url)[0, 16]
    end

    # :primed, :sent, :nothing or :failed. Never raises.
    def pass : Symbol
      @last_failure = nil
      settings = @config.call
      url, token = settings[:url], settings[:token]
      return :nothing unless url && token && @redis.get(LEASE_KEY) == @owner

      fp = Streamer.fingerprint(url)
      newest = @audit.newest_id
      stored, _, digits = @redis.get(CURSOR_KEY).to_s.partition(':')
      return primed(fp, newest, "prime") unless stored == fp
      cursor = digits.to_i64? if digits.each_char.all?(&.ascii_number?) # strict: no sign, no spaces
      unless cursor && cursor <= newest
        LOG.warn { "SIEM cursor is unreadable or ahead of the audit log: starting again from the newest event" }
        return primed(fp, newest, "force")
      end
      return :nothing unless (cursor = bound(fp, cursor, newest))
      return :nothing if cursor >= newest

      body, last = render(Siem.cut(@audit.after(cursor, BATCH), cursor, @clock.call))
      return :nothing unless last
      send(url, token, fp, body, last)
    rescue ex
      failed(ex)
    end

    # The lease-checked, forward-only cursor step.
    def advance(fingerprint : String, id : Int64) : Bool
      move(fingerprint, id, "move")
    end

    private def primed(fp : String, newest : Int64, mode : String) : Symbol
      move(fp, newest, mode) ? :primed : :nothing
    end

    # Drops the oldest unsent rows above the limit (the kept ones counted in `dropped`); nil when the lease moved.
    private def bound(fp : String, cursor : Int64, newest : Int64) : Int64?
      floor = newest - @max_backlog.call
      return cursor if floor <= cursor
      oldest = @audit.after(cursor, 1).first?.try(&.id) || floor + 1
      return unless (moved = step(fp, floor, "move", oldest)) > 0
      LOG.warn { "SIEM backlog over the limit: dropped #{moved - 1} events" } if moved > 1
      floor
    end

    # The NDJSON of the rows that fit in MAX_BYTES (at least one) and the last id sent, nil when there is none.
    private def render(batch : Array(AuditEvent)) : {String, Int64?}
      size, last = 0, nil
      body = String.build do |io|
        batch.each do |event|
          line = Ndjson.render([event])
          break if last && size + line.bytesize > MAX_BYTES
          io << line
          size += line.bytesize
          last = event.id
        end
      end
      {body, last}
    end

    private def send(url : String, token : String, fp : String, body : String, last : Int64) : Symbol
      headers = HTTP::Headers{"Authorization" => "Bearer #{token}", "Content-Type" => "application/x-ndjson"}
      @egress.post(url, body, headers) # raises unless the answer is 2xx
      unless advance(fp, last)
        LOG.warn { "SIEM batch delivered but the lease moved: the batch will be resent" }
        @last_failure = :retryable
        return :failed
      end
      begin
        @redis.hset(STATS, "last_success_at", @clock.call.to_rfc3339)
      rescue # the batch is delivered and the cursor moved: a stats write must not fail the pass
      end
      :sent
    end

    private def move(fp : String, id : Int64, mode : String) : Bool
      step(fp, id, mode, 0_i64) > 0
    end

    private def step(fp : String, id : Int64, mode : String, oldest : Int64) : Int64
      @redis.eval(ADVANCE, [CURSOR_KEY, LEASE_KEY, DROPPED], [@owner, fp, id.to_s, mode, oldest.to_s]).as(Int64)
    end

    # One line, the exception class and an HTTP status only: messages from the egress can name the host.
    private def failed(ex : Exception) : Symbol
      @last_failure = retryable?(ex) ? :retryable : :permanent
      status = ex.as?(Notifications::DeliveryFailed).try(&.http_status)
      begin
        @redis.hset(STATS, {"last_error"    => Api.clean("#{ex.class}#{status.try { |s| " #{s}" }}", 200),
                            "last_error_at" => @clock.call.to_rfc3339})
      rescue
      end
      case ex
      when Notifications::Refused
        LOG.warn { "SIEM delivery refused: the destination URL is not allowed (#{ex.class}); fix the setting" }
      when Notifications::DeliveryFailed
        LOG.warn { Api.clean("SIEM delivery failed (#{ex.class}#{ex.http_status.try { |s| ", #{s}" }})", 200) }
      else
        LOG.warn { Api.clean("SIEM delivery failed (#{ex.class})", 200) }
      end
      :failed
    end

    private def retryable?(ex : Exception) : Bool
      return false if ex.is_a?(Notifications::Refused)
      return true unless ex.is_a?(Notifications::DeliveryFailed)
      ex.retry? || ex.http_status.in?(408, 429) || (ex.http_status || 0) >= 500
    end
  end
end
