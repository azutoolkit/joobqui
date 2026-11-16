require "../../utils/client_ip"

module JoobQUI::ControlPlane
  # Who is calling, for rate limits (sign-up, password login, recovery, federation). Behind a reverse proxy the socket's
  # peer is the proxy, so the header that proxy sets (`JOOBQUI_CLIENT_IP_HEADER`) names the caller. The same rule as
  # `Api::Request#client`: only an IP address is taken from the header, otherwise the socket's peer is used.
  module ClientAddress
    class_property header : String? = ENV["JOOBQUI_CLIENT_IP_HEADER"]?.try(&.strip.presence)

    def self.of(context : HTTP::Server::Context) : String
      ClientIp.from(context.request.headers, header) || context.request.remote_address.as?(Socket::IPAddress).try(&.address) || "unknown"
    end

    # Whether the address `of` gives is really the caller's: the trusted proxy header is configured and the request
    # carries a valid one. Otherwise it may be a proxy's address that every caller shares.
    def self.trusted?(context : HTTP::Server::Context) : Bool
      !ClientIp.from(context.request.headers, header).nil?
    end
  end
end
