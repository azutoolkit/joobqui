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
          json.field "data" { json.raw(fields["data"]? || "null") }
        end
      end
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
    @floor : EntryId?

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

    def initialize(@connect : -> Redis, @redis : Redis::PooledClient)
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

    private def read_forever : Nil
      loop do
        connection = @connect.call
        begin
          read(connection)
        ensure
          connection.close rescue nil
        end
      rescue ex
        Log.warn { "Stream reader stopped, retrying: #{ex.message}" }
        sleep 1.second
      end
    end

    private def read(connection : Redis) : Nil
      loop do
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

  # Upgrades the request and pumps events to the socket until it closes.
  def self.websocket(hub : Hub) : HTTP::WebSocketHandler
    HTTP::WebSocketHandler.new do |socket, context|
      client = Client.new
      socket.on_close { hub.remove(client) }
      hub.add(client)
      begin
        context.request.query_params["since"]?.try { |since| catch_up(hub, client, socket, since) }
      rescue ex
        Hub::Log.warn { "Stream replay failed: #{ex.message}" }
        hub.remove(client)
        socket.close rescue nil
        next
      end

      socket.on_message { |text| client.offer(Entry.new("", "pong")) if text == "ping" }
      spawn(name: "api-stream-writer") { pump(client, socket) }
    end
  end

  private def self.catch_up(hub : Hub, client : Client, socket : HTTP::WebSocket, since : String) : Nil
    entries, gap = hub.replay(since)
    socket.send(Wire.local(since, "stream.gap", {missed: 0}.to_json)) if gap
    entries.each { |entry| socket.send(entry.message) }
    client.floor = entries.last?.try { |e| EntryId.parse?(e.id) } || EntryId.parse?(since)
  end

  private def self.pump(client : Client, socket : HTTP::WebSocket) : Nil
    while entry = client.queue.receive?
      next if client.stale?(entry)

      missed = client.take_missed
      socket.send(Wire.local(entry.id, "stream.gap", {missed: missed}.to_json)) if missed > 0
      socket.send(entry.message)
    end
  rescue IO::Error
    # the browser went away; on_close removes the client
  end
end
