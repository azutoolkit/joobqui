require "./client"
require "../../api/auth"
require "../../api/role"

module JoobQUI::Licensing
  class LicensedAuthenticator < JoobQUI::Api::Authenticator
    def initialize(@identity : RemoteIdentity); end

    def authenticate(context : HTTP::Server::Context) : JoobQUI::Api::Principal?
      header = context.request.headers["Authorization"]?.to_s
      cookie = context.request.cookies["joobqui.saas"]?.try(&.value)
      bearer = header.starts_with?("Bearer ")
      return nil unless header.empty? || bearer
      token = bearer ? header.byte_slice(7) : cookie
      return nil unless token
      identity = @identity.identity(token) || return nil
      role = JoobQUI::Api::Role.from_wire?(identity.role) || return nil
      # No local account ID is inferred from an email or a SaaS numeric ID.
      # Authority comes from the current SaaS membership on every cache refresh.
      JoobQUI::Api::Principal.new("saas:#{identity.organization_id}:#{identity.subject}", cookie: !bearer, role: role, alive: -> { alive?(token) })
    end

    private def alive?(token : String) : Bool
      !@identity.identity(token).nil?
    rescue Failure
      false
    end
  end

  class SafeRequestLog
    include ::HTTP::Handler

    def call(context : ::HTTP::Server::Context) : Nil
      started = Time.instant
      call_next(context)
    ensure
      ::Log.info { {event: "licensed_request", method: context.request.method, status: context.response.status_code, duration_ms: (Time.instant - (started || Time.instant)).total_milliseconds.round(2)}.to_json }
    end
  end
end
