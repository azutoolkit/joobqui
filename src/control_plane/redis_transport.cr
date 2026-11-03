require "socket"
require "openssl"
require "uri"
require "./job_ports"
require "../services/joobqui/redis_endpoint"

module JoobQUI::ControlPlane
  alias RedisEndpoint = JoobQ::RedisStore::Endpoint

  class DestinationPolicy
    alias Resolver = (String, Int32) -> Array(Socket::IPAddress)

    def initialize(@resolver : Resolver = ->(host : String, port : Int32) { Socket::Addrinfo.tcp(host, port, timeout: 2.seconds).map(&.ip_address).uniq }); end

    def resolve(endpoint : RedisEndpoint) : Socket::IPAddress
      addresses = @resolver.call(endpoint.host, endpoint.port)
      raise ApiFailure.new(503, "redis_destination_refused") if addresses.empty? || addresses.any? { |a| !DestinationPolicy.public?(a) }
      addresses.first
    rescue ApiFailure
      raise ApiFailure.new(503, "redis_destination_refused")
    rescue
      raise ApiFailure.new(503, "redis_dns_unavailable")
    end

    def self.public?(ip : Socket::IPAddress) : Bool
      if f = Socket::IPAddress.parse_v4_fields?(ip.address)
        a, b, c, d = f
        return false if {0, 10, 127}.includes?(a) || a >= 224 || (a == 100 && (b & 0xc0) == 64) || (a == 169 && b == 254) || (a == 172 && (b & 0xf0) == 16) || (a == 192 && b == 168) || (a == 198 && {18, 19}.includes?(b))
        return false if (a == 192 && b == 0) || (a == 192 && b == 88 && c == 99) || (a == 198 && b == 51 && c == 100) || (a == 203 && b == 0 && c == 113)
        return true
      end
      v = Socket::IPAddress.parse_v6_fields?(ip.address) || return false
      # Global unicast only; deny transition, documentation and special-purpose ranges.
      (v[0] & 0xe000) == 0x2000 && v[0] != 0x2002 && !(v[0] == 0x2001 && (v[1] < 0x0200 || v[1] == 0x0db8)) && !(v[0] == 0x3fff && v[1] < 0x1000)
    end
  end

  class RedisCommandRefused < ApiFailure
    def initialize
      super(503, "redis_command_refused")
    end
  end

  abstract class RedisConnection
    def values(arguments : Array(String)) : Array(String)?
      raise RedisCommandRefused.new
    end

    abstract def command(arguments : Array(String)) : String?
    abstract def close : Nil
  end

  abstract class RedisConnector
    abstract def connect(endpoint : RedisEndpoint) : RedisConnection
  end

  # Minimal RESP2 transport: no automatic retries of mutations. Reply sizes and
  # total command time are bounded, including trickled responses.
  class TLSRedisConnection < RedisConnection
    def initialize(@raw : TCPSocket, @io : IO); end

    def command(arguments : Array(String)) : String?
      result = values(arguments)
      return nil unless result
      raise ApiFailure.new(503, "redis_reply_unavailable") unless result.size == 1
      result.first
    end

    def values(arguments : Array(String)) : Array(String)?
      finished = ::Channel(Nil).new(1)
      spawn do
        select
        when finished.receive
        when timeout(5.seconds)
          @raw.close rescue nil
        end
      end
      begin
        @io << "*#{arguments.size}\r\n"
        arguments.each { |arg| @io << "$#{arg.bytesize}\r\n" << arg << "\r\n" }
        @io.flush
        prefix = @io.read_byte || raise IO::EOFError.new
        if prefix == '*'.ord
          count = line.to_i
          return nil if count == -1
          raise IO::Error.new("Invalid array") unless (0..64).includes?(count)
          total = 0
          Array.new(count) do
            item = scalar((@io.read_byte || raise IO::EOFError.new), false) || raise IO::Error.new("Invalid array")
            total += item.bytesize
            raise IO::Error.new("Reply too large") if total > 262144
            item
          end
        else
          value = scalar(prefix)
          value ? [value] : nil
        end
      rescue ex : RedisCommandRefused
        # A complete RESP error is a usable connection, never expose its text.
        raise ex
      rescue
        close
        raise ApiFailure.new(503, "redis_outcome_unavailable")
      ensure
        finished.send(nil)
      end
    end

    private def line : String
      text = @io.gets('\n', 4096, chomp: false) || raise IO::EOFError.new
      raise IO::Error.new("Invalid reply") unless text.ends_with?("\r\n")
      text[0...-2]
    end

    private def scalar(prefix : UInt8, allow_error : Bool = true) : String?
      value = line
      case prefix.chr
      when '+' then value
      when ':' then value.to_i64.to_s
      when '-'
        raise IO::Error.new("Invalid array") unless allow_error
        raise RedisCommandRefused.new
      when '$'
        count = value.to_i
        return nil if count == -1
        raise IO::Error.new("Reply too large") unless (0..262144).includes?(count)
        bytes = Bytes.new(count)
        @io.read_fully(bytes)
        raise IO::Error.new("Invalid reply") unless @io.read_byte == 13 && @io.read_byte == 10
        String.new(bytes)
      else
        raise IO::Error.new("Invalid reply")
      end
    end

    def close : Nil
      @raw.close rescue nil
    end
  end

  class TLSRedisConnector < RedisConnector
    def initialize(@policy : DestinationPolicy = DestinationPolicy.new, @tls_context : OpenSSL::SSL::Context::Client = OpenSSL::SSL::Context::Client.new); end

    def connect(endpoint : RedisEndpoint) : RedisConnection
      address = @policy.resolve(endpoint)
      raw = TCPSocket.new(address.address, endpoint.port, connect_timeout: 2.seconds)
      raw.read_timeout = 2.seconds
      raw.write_timeout = 2.seconds
      finished = ::Channel(Nil).new(1)
      spawn do
        select
        when finished.receive
        when timeout(5.seconds)
          raw.close rescue nil
        end
      end
      # The validated IP is used for TCP; the original host remains TLS SNI and
      # certificate identity. No redirects, secondary resolution or TLS bypass.
      io = OpenSSL::SSL::Socket::Client.new(raw, context: @tls_context, sync_close: true, hostname: endpoint.host)
      conn = TLSRedisConnection.new(raw, io)
      raise ApiFailure.new(503, "redis_authentication_unavailable") unless conn.command(["AUTH", endpoint.user, endpoint.password]) == "OK"
      if endpoint.database != 0
        raise ApiFailure.new(503, "redis_database_unavailable") unless conn.command(["SELECT", endpoint.database.to_s]) == "OK"
      end
      conn
    rescue
      raw.try(&.close)
      raise ApiFailure.new(503, "redis_connection_unavailable")
    ensure
      finished.try(&.send(nil))
    end
  end
end
