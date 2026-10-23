require "http/client"
require "openssl"
require "socket"
require "uri"

module JoobQUI::Api::Notifications
  # The destination may not be called: wrong scheme, or an address inside the network.
  class Refused < Exception
  end

  # The call went out and failed. `retry?` says whether trying again could help (network trouble, 5xx, 429).
  class DeliveryFailed < Exception
    getter? retry : Bool
    # Not named `status`: Azu's error logger treats any exception with a `status` as an HTTP error.
    getter http_status : Int32?

    def initialize(message : String, @retry : Bool, @http_status : Int32? = nil)
      super(message)
    end
  end

  # The only way notifications reach a URL. Webhook URLs are typed in by an admin, so left alone they would let that
  # admin (or anyone who gets hold of the account) aim the server at its own network: cloud metadata at 169.254.169.254,
  # Redis, the database. Every call therefore resolves the name first and refuses private, loopback, link-local and other
  # internal addresses, then connects to the address it checked (so the name cannot change its answer in between) and
  # follows no redirects. Plain http and internal hosts are for development only: `JOOBQUI_ALLOW_PRIVATE_WEBHOOKS=true`.
  class Egress
    CONNECT_TIMEOUT = 5.seconds
    IO_TIMEOUT      = 5.seconds
    DEADLINE        = 15.seconds # the whole call, so a server that trickles bytes cannot hold a fiber forever
    RESOLVE_TIMEOUT = 5.seconds

    alias Resolver = String -> Array(Socket::IPAddress)

    getter? allow_private : Bool

    def initialize(@allow_private : Bool = Egress.allow_private_from_env?, @resolver : Resolver = ->Egress.resolve(String), @deadline : Time::Span = DEADLINE)
    end

    def self.allow_private_from_env? : Bool
      ENV["JOOBQUI_ALLOW_PRIVATE_WEBHOOKS"]?.try(&.strip.downcase) == "true"
    end

    def self.resolve(host : String) : Array(Socket::IPAddress)
      result = ::Channel(Array(Socket::IPAddress) | Exception).new(1)
      spawn do
        result.send(Socket::Addrinfo.resolve(host, 443, type: Socket::Type::STREAM).map(&.ip_address).uniq)
      rescue ex
        result.send(ex)
      end
      select
      when found = result.receive
        found.is_a?(Exception) ? raise(found) : found
      when timeout(RESOLVE_TIMEOUT)
        raise Refused.new("The host name did not resolve in time")
      end
    end

    # The URL and the addresses it may be called at, or `Refused`.
    def check(url : String) : {URI, Array(Socket::IPAddress)}
      text = url.strip
      uri = begin
        URI.parse(text)
      rescue URI::Error
        raise Refused.new("The URL is not valid")
      end
      scheme = uri.scheme.try(&.downcase)
      raise Refused.new("The URL must use https") unless scheme == "https" || (scheme == "http" && allow_private?)
      host = uri.hostname.presence || raise Refused.new("The URL has no host")
      raise Refused.new("The URL must not carry a user name or password") if uri.user || uri.password
      raise Refused.new("The URL must not contain spaces or line breaks") if text.each_char.any? { |c| c.whitespace? || c.ascii_control? }

      addresses = begin
        @resolver.call(host)
      rescue ex : Refused
        raise ex
      rescue
        raise Refused.new("The host name does not resolve")
      end
      raise Refused.new("The host name does not resolve") if addresses.empty?
      unless allow_private?
        addresses.each { |address| raise Refused.new("The URL points inside the network, which is not allowed") if Egress.internal?(address) }
      end
      {uri, addresses}
    end

    # What a call to a destination holds, so the caller can cancel it: once cancelled nothing more is connected or sent.
    private class Call
      def initialize
        @lock = Sync::Mutex.new
        @cancelled = false
        @sockets = [] of IO
      end

      def cancelled? : Bool
        @lock.synchronize { @cancelled }
      end

      # Keeps track of a raw socket so `cancel` can close it (closing the TLS layer too would race the fiber using it; the
      # closed socket makes that fiber's next read or write fail); refuses (and closes it) when the call is already over.
      def register(io : IO) : Bool
        @lock.synchronize do
          if @cancelled
            io.close rescue nil
            return false
          end
          @sockets << io
          true
        end
      end

      def cancel : Nil
        @lock.synchronize do
          @cancelled = true
          @sockets.each { |io| io.close rescue nil }
        end
      end
    end

    TOO_LATE = "The destination did not answer in time"

    # POSTs `body` and returns the response status. Raises `Refused` or `DeliveryFailed`; never follows a redirect.
    def post(url : String, body : String, headers : HTTP::Headers) : Int32
      uri, addresses = check(url)
      outcome = ::Channel(Int32 | Exception).new(1)
      call = Call.new
      spawn do
        outcome.send(exchange(uri, addresses, body, headers, call))
      rescue ex
        outcome.send(ex)
      end
      select
      when result = outcome.receive
        raise result if result.is_a?(Exception)
        result
      when timeout(@deadline)
        call.cancel
        raise DeliveryFailed.new(TOO_LATE, retry: true)
      end
    end

    private def exchange(uri : URI, addresses : Array(Socket::IPAddress), body : String, headers : HTTP::Headers, call : Call) : Int32
      tls = uri.scheme.try(&.downcase) == "https"
      port = uri.port || (tls ? 443 : 80)
      socket = connect(addresses, port, call)
      socket.read_timeout = IO_TIMEOUT
      socket.write_timeout = IO_TIMEOUT
      io : IO = socket
      begin
        io = handshake(socket, uri) if tls
        raise DeliveryFailed.new(TOO_LATE, retry: true) if call.cancelled?
      rescue ex
        socket.close rescue nil # whatever went wrong before the request, the raw socket does not outlive it
        raise ex
      end

      client = HTTP::Client.new(io, uri.hostname.to_s, port)
      begin
        status = 0
        client.post(uri.request_target, headers, body) do |response|
          status = response.status_code
          response.body_io.skip(1024) rescue nil # the body is not needed; take a little of it so the answer is read through
        end
        raise DeliveryFailed.new("The destination answered #{status}", retry: status >= 500 || status == 429, http_status: status) unless 200 <= status < 300

        status
      ensure
        io.close rescue nil
        socket.close rescue nil
      end
    rescue ex : DeliveryFailed | Refused
      raise ex
    rescue ex : IO::Error | OpenSSL::SSL::Error | Socket::Error
      raise DeliveryFailed.new("#{ex.class.name.split("::").last}: the destination could not be reached", retry: true)
    end

    # TLS over the socket already connected to the checked address. A failed handshake closes the raw socket, and a
    # certificate that does not verify (or a name that does not match) is not worth retrying.
    private def handshake(socket : TCPSocket, uri : URI) : IO
      OpenSSL::SSL::Socket::Client.new(socket, context: OpenSSL::SSL::Context::Client.new, sync_close: true, hostname: uri.hostname)
    rescue ex : OpenSSL::SSL::Error
      socket.close rescue nil
      text = ex.message.to_s.downcase
      untrusted = text.includes?("verif") || text.includes?("certificate") || text.includes?("hostname")
      raise DeliveryFailed.new(untrusted ? "TLS failed: the destination's certificate was not accepted" : "TLS failed: the handshake did not complete", retry: !untrusted)
    end

    # Each address is tried in turn; the call is checked before every attempt so one that timed out never connects late.
    private def connect(addresses : Array(Socket::IPAddress), port : Int32, call : Call) : TCPSocket
      last = nil.as(Exception?)
      addresses.each do |address|
        raise DeliveryFailed.new(TOO_LATE, retry: true) if call.cancelled?

        socket = TCPSocket.new(address.address, port, connect_timeout: CONNECT_TIMEOUT)
        return socket if call.register(socket)

        raise DeliveryFailed.new(TOO_LATE, retry: true)
      rescue ex : Socket::Error | IO::Error
        last = ex
      end
      raise DeliveryFailed.new("The destination could not be reached#{last ? " (#{last.class.name.split("::").last})" : ""}", retry: true)
    end

    # Private, loopback, link-local, unspecified, multicast, reserved and carrier-grade NAT ranges, in either IP version,
    # including IPv4 inside IPv6 (`::ffff:10.0.0.1`, NAT64, 6to4).
    def self.internal?(address : Socket::IPAddress) : Bool
      text = address.address
      if v4 = Socket::IPAddress.parse_v4_fields?(text)
        return internal_v4?(v4)
      end

      v6 = Socket::IPAddress.parse_v6_fields?(text) || return true # not an address we can reason about: refuse
      first = v6[0]
      embedded = nil.as(StaticArray(UInt8, 4)?)
      if v6[0] == 0 && v6[1] == 0 && v6[2] == 0 && v6[3] == 0 && v6[4] == 0 && (v6[5] == 0xffff || v6[5] == 0)
        return true if v6[5] == 0 && v6[6] == 0 && v6[7] <= 1 # :: and ::1
        embedded = bytes_of(v6[6], v6[7])                     # ::ffff:a.b.c.d and the old ::a.b.c.d
      elsif v6[0] == 0x64 && v6[1] == 0xff9b && v6[2] == 0 && v6[3] == 0 && v6[4] == 0 && v6[5] == 0
        embedded = bytes_of(v6[6], v6[7]) # NAT64
      elsif first == 0x2002
        embedded = bytes_of(v6[1], v6[2]) # 6to4
      end
      return internal_v4?(embedded) if embedded

      (first & 0xfe00) == 0xfc00 ||          # unique local fc00::/7
        (first & 0xffc0) == 0xfe80 ||        # link-local fe80::/10
        (first & 0xffc0) == 0xfec0 ||        # site-local (deprecated)
        (first & 0xff00) == 0xff00 ||        # multicast
        (first == 0x2001 && v6[1] == 0x0db8) # documentation
    end

    private def self.bytes_of(high : UInt16, low : UInt16) : StaticArray(UInt8, 4)
      StaticArray[(high >> 8).to_u8, (high & 0xff).to_u8, (low >> 8).to_u8, (low & 0xff).to_u8]
    end

    private def self.internal_v4?(a : StaticArray(UInt8, 4)) : Bool
      a[0] == 0 || a[0] == 10 || a[0] == 127 || a[0] >= 224 || # this-network, private, loopback, multicast and reserved
        (a[0] == 100 && (a[1] & 0xc0) == 64) ||                # carrier-grade NAT 100.64/10
        (a[0] == 169 && a[1] == 254) ||                        # link-local, cloud metadata
        (a[0] == 172 && (a[1] & 0xf0) == 16) ||                # 172.16/12
        (a[0] == 192 && a[1] == 168) ||                        # 192.168/16
        (a[0] == 192 && a[1] == 0 && a[2] == 0) ||             # 192.0.0/24 protocol assignments
        (a[0] == 198 && (a[1] & 0xfe) == 18)                   # benchmarking 198.18/15
    end

    # What a call that reads the answer returns: the status (any, 4xx and 5xx included: the caller decides) and the body.
    record Reply, status : Int32, body : String

    MAX_REPLY = 1_048_576

    # GET, for the single sign-on provider's discovery document and keys. Same rules as `post`: the address is checked and
    # pinned, nothing is followed, the whole call has a deadline. The body is read up to `max` bytes; a longer one fails.
    def get(url : String, headers : HTTP::Headers = HTTP::Headers.new, max : Int32 = MAX_REPLY) : Reply
      fetch("GET", url, nil, headers, max)
    end

    # POST of a form (`application/x-www-form-urlencoded`), for the single sign-on token endpoint.
    def post_form(url : String, form : String, headers : HTTP::Headers = HTTP::Headers.new, max : Int32 = MAX_REPLY) : Reply
      headers = headers.dup
      headers["Content-Type"] = "application/x-www-form-urlencoded"
      fetch("POST", url, form, headers, max)
    end

    private def fetch(method : String, url : String, body : String?, headers : HTTP::Headers, max : Int32) : Reply
      uri, addresses = check(url)
      outcome = ::Channel(Reply | Exception).new(1)
      call = Call.new
      spawn do
        outcome.send(exchange_reply(method, uri, addresses, body, headers, max, call))
      rescue ex
        outcome.send(ex)
      end
      select
      when result = outcome.receive
        raise result if result.is_a?(Exception)
        result
      when timeout(@deadline)
        call.cancel
        raise DeliveryFailed.new(TOO_LATE, retry: true)
      end
    end

    private def exchange_reply(method : String, uri : URI, addresses : Array(Socket::IPAddress), body : String?, headers : HTTP::Headers, max : Int32, call : Call) : Reply
      tls = uri.scheme.try(&.downcase) == "https"
      port = uri.port || (tls ? 443 : 80)
      socket = connect(addresses, port, call)
      socket.read_timeout = IO_TIMEOUT
      socket.write_timeout = IO_TIMEOUT
      io : IO = socket
      begin
        io = handshake(socket, uri) if tls
        raise DeliveryFailed.new(TOO_LATE, retry: true) if call.cancelled?
      rescue ex
        socket.close rescue nil
        raise ex
      end

      client = HTTP::Client.new(io, uri.hostname.to_s, port)
      begin
        reply = nil
        client.exec(method, uri.request_target, headers, body) do |response|
          text = String.build { |s| IO.copy(IO::Sized.new(response.body_io, max + 1), s) }
          raise DeliveryFailed.new("The answer is larger than #{max} bytes", retry: false) if text.bytesize > max

          reply = Reply.new(response.status_code, text)
        end
        reply || raise DeliveryFailed.new("The destination gave no answer", retry: true)
      ensure
        io.close rescue nil
        socket.close rescue nil
      end
    rescue ex : DeliveryFailed | Refused
      raise ex
    rescue ex : IO::Error | OpenSSL::SSL::Error | Socket::Error
      raise DeliveryFailed.new("#{ex.class.name.split("::").last}: the destination could not be reached", retry: true)
    end
  end
end
