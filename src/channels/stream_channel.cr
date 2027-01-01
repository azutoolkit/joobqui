module JoobQUI::Api
  # The live feed (`GET /api/v1/stream`) as an Azu channel. Azu has authenticated the caller and done the handshake
  # (`Channel::Upgrader`, with `origin_allowed?` below); the handler's routing hook has checked the cap and left the caller's
  # `Stream::Session` on the call. Azu runs the channel on the upgraded socket.
  #
  # One fiber writes the socket (events, text pongs and pings go through the client's queue and this fiber), so frames
  # never interleave. It writes with `socket.send`, not with the channel's `send`: that one puts the frame in a queue of
  # Azu's with a writer of its own, which would be a second writer beside this fiber, would end a slow peer with 1013
  # instead of telling it what it missed (`stream.gap`), and would lose the close frame `shut` is about to cut off.
  # Every `ping_every` it asks whether the caller's session still holds and whether the peer is
  # still there (nothing heard for three intervals drops it). Azu's own heartbeat and idle timeout are off for this
  # channel: their period is one setting for the process, and this one belongs to the upgrader that opened the socket.
  class StreamChannel < Azu::Channel
    def self.ping_interval : Time::Span?
      nil
    end

    def self.idle_timeout : Time::Span?
      nil
    end

    # A browser always names the page opening a WebSocket in `Origin`, and SameSite does not keep another origin on the
    # same site (a sibling port or subdomain) from using the signed-in cookie. Only our own origin may. A script sends no
    # `Origin`, or sends a bearer token, which no other site can make a browser add.
    def self.origin_allowed?(request : HTTP::Request) : Bool
      origin = request.headers["Origin"]? || return true
      return true if request.headers.has_key?("Authorization")

      host = request.headers["Host"]?.try(&.downcase)
      !host.nil? && URI.parse(origin).authority.try(&.downcase) == host
    rescue URI::Error
      false
    end

    @client = Stream::Client.new
    @session : Stream::Session?

    def on_connect
      session = context.joobqui_stream_session || raise "StreamChannel opened without a Stream::Session"
      @session = session
      session.hub.add(@client)
      begin
        params["since"]?.try { |since| catch_up(session.hub, since) }
      rescue ex
        Stream::Hub::Log.warn { "Stream replay failed: #{ex.message}" }
        session.hub.remove(@client)
        socket.close(HTTP::WebSocket::CloseCode::NormalClosure) rescue nil
        return
      end
      spawn(name: "api-stream-writer") { pump(session) }
    end

    # Anything received from the peer (a message, a ping, a pong) proves it is still there.
    def on_message(message : String)
      @client.heard
      @client.offer(Stream::Entry.new("", "pong")) if message == "ping"
    end

    def on_binary(binary : Bytes)
      @client.heard
    end

    def on_ping(message : String) # the standard library replies
      @client.heard
    end

    def on_pong(message : String)
      @client.heard
    end

    def on_close(code : HTTP::WebSocket::CloseCode?, message : String?)
      @session.try(&.hub.remove(@client))
    end

    private def catch_up(hub : Stream::Hub, since : String) : Nil
      entries, gap = hub.replay(since)
      socket.send(Stream::Wire.local(since, "stream.gap", {missed: 0}.to_json)) if gap
      entries.each { |entry| socket.send(entry.message) }
      @client.floor = entries.last?.try { |e| Stream::EntryId.parse?(e.id) } || Stream::EntryId.parse?(since)
    end

    # Waits for the next event, but never past the next check: the check is due every `ping_every` however
    # busy the stream is (a timer restarted by each event would never fire while events flow).
    private def pump(session : Stream::Session) : Nil
      ping_every = session.ping_every
      next_check = Time.instant + ping_every
      ended : String? = nil
      loop do
        select
        when entry = @client.queue.receive?
          break unless entry

          write(entry)
        when timeout({next_check - Time.instant, 0.seconds}.max)
        end
        next if Time.instant < next_check

        next_check = Time.instant + ping_every
        unless session.principal.alive?
          ended = "session ended"
          break
        end
        if @client.silent_for > ping_every * 3
          Stream::Hub::Log.info { "Dropping a live connection that went quiet" }
          break
        end
        socket.ping
      end
      ended.try { |reason| socket.close(HTTP::WebSocket::CloseCode::PolicyViolation, reason) }
    rescue IO::Error
      # the browser went away, or stopped reading
    ensure
      session.hub.remove(@client)
      shut
    end

    private def write(entry : Stream::Entry) : Nil
      return if @client.stale?(entry)

      missed = @client.take_missed
      socket.send(Stream::Wire.local(entry.id, "stream.gap", {missed: missed}.to_json)) if missed > 0
      socket.send(entry.message)
    end

    # A connection we end is really closed, not left for the peer to close: the close frame, then the connection.
    private def shut : Nil
      socket.close(HTTP::WebSocket::CloseCode::NormalClosure) rescue nil
      @transport.try(&.close) rescue nil
    end
  end
end
