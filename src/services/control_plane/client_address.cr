module JoobQUI::ControlPlane
  # Who is calling, for rate limits (sign-up, password login, recovery, federation). Behind a reverse proxy the socket's
  # peer is the proxy, so the header that proxy sets (`JOOBQUI_CLIENT_IP_HEADER`) names the caller. The same rule as
  # `Api::Request#client`: only an IP address is taken from the header, otherwise the socket's peer is used.
  module ClientAddress
    class_property header : String? = ENV["JOOBQUI_CLIENT_IP_HEADER"]?.try(&.strip.presence)

    def self.of(context : HTTP::Server::Context) : String
      forwarded = header.try { |name| context.request.headers[name]?.try(&.split(',').first.strip.presence) }
      forwarded = nil unless forwarded && ip_address?(forwarded)
      forwarded || context.request.remote_address.as?(Socket::IPAddress).try(&.address) || "unknown"
    end

    # Whether the address `of` gives is really the caller's: the trusted proxy header is configured and the request
    # carries a valid one. Otherwise it may be a proxy's address that every caller shares.
    def self.trusted?(context : HTTP::Server::Context) : Bool
      name = header || return false
      value = context.request.headers[name]?.try(&.split(',').first.strip.presence) || return false
      ip_address?(value)
    end

    private def self.ip_address?(value : String) : Bool
      Socket::IPAddress.new(value, 0)
      true
    rescue Socket::Error
      false
    end
  end
end
