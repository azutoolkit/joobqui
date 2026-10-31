require "http"
require "json"
require "redis"

# The live feed (`GET /api/v1/stream`, WebSocket). Events come from the Redis stream JoobQ appends to
# (`joobq:events`), so one reader fiber per process serves every browser, and a client that reconnects
# with `?since=<id>` is caught up from the stream first.
module JoobQUI::Api::Stream
  STREAM = JoobQ::RedisEventSink::STREAM

  # A stream id such as `1700000000000-3`, ordered the way Redis orders them.
  struct EntryId
    include Comparable(EntryId)

    getter ms : Int64
    getter seq : Int64

    def initialize(@ms : Int64, @seq : Int64)
    end

    def self.parse?(text : String) : EntryId?
      match = text.match(/\A(\d+)-(\d+)\z/) || return
      new(match[1].to_i64, match[2].to_i64)
    rescue ArgumentError
      nil # too large for 64 bits
    end

    def <=>(other : EntryId) : Int32
      {ms, seq} <=> {other.ms, other.seq}
    end

    def to_s(io : IO) : Nil
      io << ms << '-' << seq
    end
  end

  # One entry of the stream as a wire envelope `{v, id, ts, type, data}`.
  record Entry, id : String, message : String

  module Wire
    def self.entry(id : String, fields : Hash(String, String)) : String
      JSON.build do |json|
        json.object do
          json.field "v", 1
          json.field "id", id
          json.field "ts", fields["ts"]?.try(&.to_i64?) || 0_i64
          json.field "type", fields["type"]? || "unknown"
          json.field "data" { json.raw(data_of(fields["type"]?, fields["data"]?)) }
        end
      end
    end

    # Events that carry nothing a job or a workflow said (and that this process makes itself) pass as they are; the
    # rest, which can hold job errors and workflow event payloads, go through the same redaction as the REST answers
    # (secret-looking keys masked, secrets in error texts masked), also on a `?since=` replay. Data that does not parse as
    # JSON is dropped: it cannot be checked.
    PLAIN = %w[metrics.tick stream.gap stream.reset]

    def self.data_of(type : String?, raw : String?) : String
      return "null" unless raw
      return raw if type && PLAIN.includes?(type)

      JobPayload.redact(JSON.parse(raw)).to_json
    rescue JSON::ParseException
      "null"
    end

    def self.local(id : String, type : String, data : String) : String
      entry(id, {"ts" => Time.utc.to_unix_ms.to_s, "type" => type, "data" => data})
    end

    # `[[id, [field, value, ...]], ...]` as Redis returns it.
    def self.entries(raw) : Array(Entry)
      list = raw.as?(Array) || return [] of Entry
      list.compact_map do |item|
        pair = item.as?(Array) || next
        id = pair[0]?.as?(String) || next
        flat = pair[1]?.as?(Array) || next
        fields = {} of String => String
        flat.each_slice(2) { |kv| fields[kv[0].to_s] = kv[1].to_s }
        Entry.new(id, entry(id, fields))
      end
    end
  end

  # One connected browser: a bounded queue (a slow client loses events, never memory) and a replay floor.
  class Client
    CAPACITY = 512

    getter queue = ::Channel(Entry).new(CAPACITY)
    @missed = Atomic(Int32).new(0)
    @heard = Atomic(Int64).new(Time.utc.to_unix_ms)
    @floor : EntryId?

    # Anything received from the peer (a message, a ping, a pong) proves it is still there.
    def heard : Nil
      @heard.set(Time.utc.to_unix_ms)
    end

    def silent_for : Time::Span
      (Time.utc.to_unix_ms - @heard.get).milliseconds
    end

    # Events at or below the floor were already sent during replay.
    def floor=(id : EntryId?)
      @floor = id
    end

    def offer(entry : Entry) : Nil
      select
      when @queue.send(entry)
      else
        @missed.add(1)
      end
    rescue ::Channel::ClosedError
      # the client disconnected while an event was on its way to it
    end

    def stale?(entry : Entry) : Bool
      floor = @floor || return false
      id = EntryId.parse?(entry.id) || return false
      id <= floor
    end

    def take_missed : Int32
      @missed.swap(0)
    end

    def close : Nil
      @queue.close
    end
  end

  # Reads the Redis stream once for the whole process and fans events out to clients.
  class Hub
    Log = ::Log.for("joobqui.stream")

    BLOCK_MS = 2_000
    REPLAY   = 1_000

    getter last_id : String = "0-0"
    RESYNC_AFTER = 30.seconds # how often the reader checks that the stream is still the one it is reading

    def initialize(@connect : -> ::Redis, @redis : ::Redis::PooledClient)
      @clients = [] of Client
      @lock = Sync::Mutex.new
    end

    def start : Nil
      @last_id = latest_id
      spawn(name: "api-stream-reader") { read_forever }
    end

    def add(client : Client) : Nil
      @lock.synchronize { @clients << client }
    end

    def remove(client : Client) : Nil
      @lock.synchronize { @clients.delete(client) }
      client.close
    end

    def size : Int32
      @lock.synchronize { @clients.size }
    end

    # Pushes an event that is not in the Redis stream (like `metrics.tick`). It carries the id of the
    # last stored event, so a client resuming with `?since=` is not thrown off.
    def broadcast(type : String, data : String) : Nil
      deliver(Entry.new("", Wire.local(@last_id, type, data)))
    end

    # Everything after `since` (exclusive); `gap` is true when the stream may have been trimmed past it.
    def replay(since : String) : {Array(Entry), Bool}
      return {[] of Entry, false} unless EntryId.parse?(since)

      entries = Wire.entries(@redis.command(["XRANGE", STREAM, "(#{since}", "+", "COUNT", REPLAY.to_s]))
      oldest = Wire.entries(@redis.command(["XRANGE", STREAM, "-", "+", "COUNT", "1"])).first?
      known = !Wire.entries(@redis.command(["XRANGE", STREAM, since, since])).empty?
      gap = !known && !!oldest && (EntryId.parse?(oldest.id).try { |o| o > EntryId.parse?(since).not_nil! } || false)
      {entries, gap || entries.size >= REPLAY}
    end

    private def latest_id : String
      Wire.entries(@redis.command(["XREVRANGE", STREAM, "+", "-", "COUNT", "1"])).first?.try(&.id) || "0-0"
    end

    # After the reader lost its connection, or while nothing has arrived for a while: is the stream still the
    # one being read? If it was deleted, flushed or recreated, or trimmed past the last entry read, clients
    # cannot be caught up, so they are told to refetch (`stream.gap` with `missed: 0`). Trimming removes the
    # oldest entries first, so if the last entry read is still there nothing after it was lost.
    def resync : Bool
      return false unless changed?

      @last_id = latest_id
      Log.warn { "The event stream changed under the reader; clients will refetch" }
      broadcast("stream.gap", {missed: 0}.to_json)
      true
    end

    private def changed? : Bool
      info = stream_info
      return @last_id != "0-0" if info.nil? # the key is gone

      return false if @last_id == "0-0" # nothing read yet, so nothing can have been lost from what was read
      last = EntryId.parse?(@last_id) || return false
      newest = info["last-generated-id"]?.try { |id| EntryId.parse?(id) } || return false
      return true if newest < last # recreated: its ids restarted below where the reader is

      newest > last && Wire.entries(@redis.command(["XRANGE", STREAM, @last_id, @last_id])).empty?
    end

    # The stream's metadata, or nil when the key does not exist. Any other failure (Redis unreachable, a
    # timeout) is not "the stream is gone": it propagates, and the reader retries.
    private def stream_info : Hash(String, String)?
      flat = @redis.command(["XINFO", "STREAM", STREAM]).as?(Array) || return
      flat.each_slice(2).to_h { |(key, value)| {key.to_s, value.to_s} }
    rescue ex : ::Redis::Error
      raise ex unless ex.message.to_s.matches?(/no such key/i)
    end

    private def read_forever : Nil
      first = true
      loop do
        connection = @connect.call
        begin
          resync unless first
          first = false
          read(connection)
        ensure
          connection.close rescue nil
        end
      rescue ex
        Log.warn { "Stream reader stopped, retrying: #{ex.message}" }
        sleep 1.second
      end
    end

    private def read(connection : ::Redis) : Nil
      checked = Time.instant
      loop do
        if Time.instant - checked > RESYNC_AFTER
          resync
          checked = Time.instant
        end
        raw = connection.command(["XREAD", "BLOCK", BLOCK_MS.to_s, "COUNT", "200", "STREAMS", STREAM, @last_id])
        streams = raw.as?(Array) || next
        streams.each do |stream|
          Wire.entries(stream.as?(Array).try(&.[1]?)).each do |entry|
            deliver(entry)
            @last_id = entry.id # after, so a `metrics.tick` is never stamped with an id whose event is still queued
          end
        end
      end
    end

    private def deliver(entry : Entry) : Nil
      clients = @lock.synchronize { @clients.dup }
      clients.each(&.offer(entry))
    end
  end

  # Opens a socket for a caller that has been authenticated and pumps events to it until it closes. One
  # fiber writes each socket (events, text pongs and pings go through its queue; the standard library
  # answers protocol pings itself), so our frames never interleave. Every `ping_every` it also asks whether
  # the caller's session still holds and whether the peer is still there (nothing heard for three intervals
  # drops it). A socket we close is really closed (`sync_close`), and a write that cannot complete in
  # `WRITE_TIMEOUT` ends the connection instead of blocking the writer.
  class Upgrader
    PING_EVERY    = 25.seconds
    WRITE_TIMEOUT = 15.seconds
    MAX_CLIENTS   = 1_000

    def initialize(@hub : Hub, @ping_every : Time::Span = PING_EVERY, @max_clients : Int32 = MAX_CLIENTS)
    end

    def full? : Bool
      @hub.size >= @max_clients
    end

    def call(context : HTTP::Server::Context, principal : Principal) : Nil
      request = context.request
      raise UpgradeRequired.new unless upgrade?(request)
      raise Error.new(400, "bad_request", "Not a valid WebSocket handshake.") unless request.version == "HTTP/1.1" && request.headers.has_key?("Host")

      key = request.headers["Sec-WebSocket-Key"]? || raise Error.new(400, "bad_request", "Sec-WebSocket-Key is missing.")
      unless request.headers["Sec-WebSocket-Version"]? == HTTP::WebSocket::Protocol::VERSION
        context.response.headers["Sec-WebSocket-Version"] = HTTP::WebSocket::Protocol::VERSION
        raise UpgradeRequired.new
      end
      raise Unavailable.new("Too many live connections; try again shortly.") if full?

      response = context.response
      response.status = :switching_protocols
      response.headers["Upgrade"] = "websocket"
      response.headers["Connection"] = "Upgrade"
      response.headers["Sec-WebSocket-Accept"] = HTTP::WebSocket::Protocol.key_challenge(key)
      response.upgrade do |io|
        io.write_timeout = WRITE_TIMEOUT if io.responds_to?(:write_timeout=)
        socket = HTTP::WebSocket.new(io, sync_close: true)
        serve(socket, context, principal)
        socket.run
      end
    end

    private def upgrade?(request : HTTP::Request) : Bool
      !!request.headers["Upgrade"]?.try(&.compare("websocket", case_insensitive: true).zero?) && request.headers.includes_word?("Connection", "Upgrade")
    end

    private def serve(socket : HTTP::WebSocket, context : HTTP::Server::Context, principal : Principal) : Nil
      client = Client.new
      socket.on_close { @hub.remove(client) }
      @hub.add(client)
      begin
        context.request.query_params["since"]?.try { |since| catch_up(client, socket, since) }
      rescue ex
        Hub::Log.warn { "Stream replay failed: #{ex.message}" }
        @hub.remove(client)
        socket.close rescue nil
        return
      end

      socket.on_message { |text| client.heard; client.offer(Entry.new("", "pong")) if text == "ping" }
      socket.on_pong { |_| client.heard }
      socket.on_ping { |_| client.heard } # the standard library replies
      spawn(name: "api-stream-writer") { pump(client, socket, principal) }
    end

    private def catch_up(client : Client, socket : HTTP::WebSocket, since : String) : Nil
      entries, gap = @hub.replay(since)
      socket.send(Wire.local(since, "stream.gap", {missed: 0}.to_json)) if gap
      entries.each { |entry| socket.send(entry.message) }
      client.floor = entries.last?.try { |e| EntryId.parse?(e.id) } || EntryId.parse?(since)
    end

    # Waits for the next event, but never past the next check: the check is due every `ping_every` however
    # busy the stream is (a timer restarted by each event would never fire while events flow).
    private def pump(client : Client, socket : HTTP::WebSocket, principal : Principal) : Nil
      next_check = Time.instant + @ping_every
      ended = false
      loop do
        select
        when entry = client.queue.receive?
          break unless entry

          write(client, socket, entry)
        when timeout({next_check - Time.instant, 0.seconds}.max)
        end
        next if Time.instant < next_check

        next_check = Time.instant + @ping_every
        unless principal.alive?
          ended = true
          break
        end
        if client.silent_for > @ping_every * 3
          Hub::Log.info { "Dropping a live connection that went quiet" }
          break
        end
        socket.ping
      end
      socket.close(HTTP::WebSocket::CloseCode::PolicyViolation, "session ended") if ended
    rescue IO::Error
      # the browser went away, or stopped reading
    ensure
      @hub.remove(client)
      socket.close rescue nil
    end

    private def write(client : Client, socket : HTTP::WebSocket, entry : Entry) : Nil
      return if client.stale?(entry)

      missed = client.take_missed
      socket.send(Wire.local(entry.id, "stream.gap", {missed: missed}.to_json)) if missed > 0
      socket.send(entry.message)
    end
  end
end
