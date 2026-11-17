require "http"
require "socket"

module JoobQUI
  # Who is calling, from the header a reverse proxy sets (`JOOBQUI_CLIENT_IP_HEADER`). A header that carries one
  # address is that address. `X-Forwarded-For` is a list the caller may start with anything and each proxy appends the
  # address it saw, so the caller's own address is the entry `proxies` places from the right (`JOOBQUI_TRUSTED_PROXIES`,
  # default 1), never the first. Any other header with several values is not believed. Only an IP address is returned.
  module ClientIp
    MAX_PROXIES = 10

    class_property proxies : Int32 = count(ENV["JOOBQUI_TRUSTED_PROXIES"]?)

    # The configured count, or 1 when it is missing or not in `1..MAX_PROXIES`.
    def self.count(value : String?) : Int32
      value.try(&.strip.to_i?).try { |n| n if (1..MAX_PROXIES).includes?(n) } || 1
    end

    def self.from(headers : HTTP::Headers, name : String?) : String?
      value = headers[name]? if name
      return unless name && value
      entries = value.split(',').map(&.strip)
      address = name.compare("X-Forwarded-For", case_insensitive: true) == 0 ? entries[-proxies]? : (entries.first if entries.size == 1)
      canonical(address) if address
    end

    # A warning for a `JOOBQUI_TRUSTED_PROXIES` that is set but not `1..MAX_PROXIES` (the count then stays 1, which on a
    # longer proxy chain puts every caller behind the same edge in one bucket).
    def self.count_warning(value : String?) : String?
      return unless value.try(&.strip.presence)
      "JOOBQUI_TRUSTED_PROXIES=#{value.not_nil!.strip.inspect} is not a number from 1 to #{MAX_PROXIES}: one proxy is assumed." if count(value) == 1 && value.not_nil!.strip != "1"
    end

    # The address in one form (lower case, IPv4-mapped IPv6 as IPv4), so one host is one bucket; nil when it is not an IP.
    private def self.canonical(value : String) : String?
      address = Socket::IPAddress.new(value, 0).address
      address.sub(/\A::ffff:(\d+\.\d+\.\d+\.\d+)\z/i, "\\1").downcase
    rescue Socket::Error
      nil
    end
  end
end
