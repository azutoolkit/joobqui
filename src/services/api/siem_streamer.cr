require "digest/sha256"

module JoobQUI::Api::Siem
  # One delivery pass at a time: sends the audit rows after the cursor to the SIEM and moves the cursor, at least once.
  # The cursor is `<fingerprint>:<id>`, the fingerprint naming the destination without holding its URL.
  class Streamer
    LOG        = ::Log.for("joobqui.siem")
    CURSOR_KEY = "joobqui:siem:cursor"
    LEASE_KEY  = "joobqui:lease:siem"
    BATCH      = 500

    # KEYS: cursor, lease. ARGV: owner, fingerprint, id, "1" to prime. Moves only while the lease holds the owner,
    # forward under the same fingerprint; priming sets the cursor when it is absent or names another destination.
    ADVANCE = <<-LUA
      if redis.call('GET', KEYS[2]) ~= ARGV[1] then return 0 end
      local current = redis.call('GET', KEYS[1])
      local fp, id = nil, nil
      if current then fp, id = string.match(current, '^(%x+):(%d+)$') end
      if ARGV[4] == '1' then
        if fp == ARGV[2] then return 0 end
      elseif fp ~= ARGV[2] or tonumber(ARGV[3]) <= tonumber(id) then
        return 0
      end
      redis.call('SET', KEYS[1], ARGV[2] .. ':' .. ARGV[3])
      return 1
      LUA

    alias Config = -> NamedTuple(url: String?, token: String?)

    @config : Config

    # `config` gives the URL and token now (a setting can change between passes); either may be absent.
    def initialize(@audit : AuditLog, @redis : ::Redis::PooledClient, @egress : Notifications::Egress,
                   config : -> T, @clock : -> Time, @owner : String) forall T
      @config = -> { c = config.call; {url: c[:url].as(String?), token: c[:token].as(String?)} }
    end

    def self.fingerprint(url : String) : String
      Digest::SHA256.hexdigest(url)[0, 16]
    end

    # :primed, :sent, :nothing or :failed. Never raises.
    def pass : Symbol
      settings = @config.call
      url, token = settings[:url], settings[:token]
      return :nothing unless url && token && @redis.get(LEASE_KEY) == @owner

      fp = Streamer.fingerprint(url)
      cursor = position(fp)
      return (move(fp, @audit.newest_id, prime: true) ? :primed : :nothing) unless cursor

      batch = Siem.cut(@audit.after(cursor, BATCH), cursor, @clock.call)
      return :nothing if batch.empty?

      deliver(url, token, batch) && advance(fp, batch.last.id) ? :sent : :failed
    rescue ex
      failed(ex)
    end

    # The lease-checked, forward-only cursor step.
    def advance(fingerprint : String, id : Int64) : Bool
      move(fingerprint, id, prime: false)
    end

    private def position(fp : String) : Int64?
      value = @redis.get(CURSOR_KEY).try(&.to_s)
      return unless value
      stored, _, id = value.partition(':')
      id.to_i64? if stored == fp
    end

    private def move(fp : String, id : Int64, prime : Bool) : Bool
      @redis.eval(ADVANCE, [CURSOR_KEY, LEASE_KEY], [@owner, fp, id.to_s, prime ? "1" : "0"]) == 1
    end

    private def deliver(url : String, token : String, batch : Array(AuditEvent)) : Bool
      headers = HTTP::Headers{"Authorization" => "Bearer #{token}", "Content-Type" => "application/x-ndjson"}
      status = @egress.post(url, Ndjson.render(batch), headers)
      return true if 200 <= status < 300
      LOG.warn { "SIEM delivery failed: the destination answered #{status}" }
      false
    end

    # One line, the exception class and an HTTP status only: messages from the egress can name the host.
    private def failed(ex : Exception) : Symbol
      case ex
      when Notifications::Refused
        LOG.error { "SIEM delivery refused: the destination URL is not allowed (#{ex.class}); fix the setting" }
      when Notifications::DeliveryFailed
        LOG.warn { Api.clean("SIEM delivery failed (#{ex.class}#{ex.http_status.try { |s| ", #{s}" }})", 200) }
      else
        LOG.warn { Api.clean("SIEM delivery failed (#{ex.class})", 200) }
      end
      :failed
    end
  end
end
