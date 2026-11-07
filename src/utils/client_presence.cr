require "socket"

module JoobQUI
  # Whether the client of a request has gone away: its end of the connection is closed. A long poll checks it before
  # it claims tasks, so a worker that died while it waited (killed, crashed, its proxy gave up) is not handed tasks it
  # will never run, each of which would then wait for its lease to expire.
  #
  # It peeks at the socket without blocking: no data yet means the client is waiting (alive); a read of zero bytes
  # means it closed its end. A request that is not on a plain socket (TLS terminated here, specs on memory IO) is
  # always taken as present. Behind a reverse proxy this sees the proxy's connection, which many proxies close when their
  # client goes away: best effort. `JOOBQUI_POLL_PEEK=off` turns the check off.
  module ClientPresence
    {% if flag?(:linux) %}
      PEEK = 0x02 | 0x40 # MSG_PEEK | MSG_DONTWAIT
    {% elsif flag?(:darwin) || flag?(:freebsd) || flag?(:openbsd) %}
      PEEK = 0x02 | 0x80
    {% else %}
      PEEK = 0
    {% end %}

    ENABLED = ENV["JOOBQUI_POLL_PEEK"]?.try(&.strip.downcase) != "off"

    def self.gone?(context : HTTP::Server::Context) : Bool
      return false unless ENABLED
      socket = context.response.@io.as?(Socket) || return false
      gone?(socket)
    end

    def self.gone?(socket : Socket) : Bool
      {% if flag?(:unix) %}
        return false if PEEK == 0 || socket.closed?

        byte = uninitialized UInt8
        read = LibC.recv(socket.fd, pointerof(byte), 1, PEEK)
        error = Errno.value
        # 0: the peer closed; -1 with EAGAIN: nothing to read yet; 1: data (the next keep-alive request)
        read == 0 || (read < 0 && {Errno::ECONNRESET, Errno::ENOTCONN}.includes?(error))
      {% else %}
        false
      {% end %}
    rescue IO::Error
      false
    end
  end
end
