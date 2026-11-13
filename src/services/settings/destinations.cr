require "uri"

module JoobQUI::Settings
  # The one rule for saved secrets that the server sends somewhere: a change to where a secret goes (or to how safely it
  # gets there) must bring the secret in the same change. Otherwise a stored password would go to whatever server an
  # admin session (or whoever holds one) names. `PUT /settings` and every connection test apply it before anything
  # connects or is saved.
  #
  # What was checked: Redis (password and URL password -> host, port, user, URL host, TLS, certificate check), mail
  # (SMTP_PASSWORD -> host, port, user; mail is live, and anyone can trigger a reset mail), single sign-on
  # (JOOBQUI_OIDC_CLIENT_SECRET -> issuer, client id; sent to the issuer's token endpoint), audit streaming
  # (JOOBQUI_SIEM_TOKEN -> JOOBQUI_SIEM_URL; sent as the bearer token). Not routes: DATABASE_URL
  # carries its own destination (a new URL replaces the secret with it), JOOBQUI_SDK_TOKEN is only received (workers send
  # it to this server), and webhook URLs and keys of notification channels live in their own table, not in settings.
  module Destinations
    alias Values = Hash(String, String)

    record Route, secret : String, present : Proc(Values, Bool), destination : Proc(Values, Array(String)),
      weakened : Proc(Values, Values, Bool), off : Proc(Values, Bool) = ->(_v : Values) { false }

    private def self.redis_uri(v : Values) : URI?
      v["REDIS_URL"]?.try { |url| URI.parse(url) rescue nil }
    end

    def self.redis_destination(v : Values) : Array(String)
      uri = redis_uri(v)
      [v["REDIS_HOST"]? || uri.try(&.host) || "localhost", v["REDIS_PORT"]? || uri.try(&.port.try(&.to_s)) || "6379",
       v["REDIS_USER"]? || uri.try(&.user) || ""]
    end

    private def self.on?(value : String?, default : Bool) : Bool
      text = value.try(&.strip.downcase) || return default
      return true if %w[1 true yes on].includes?(text)
      return false if %w[0 false no off].includes?(text)
      default
    end

    # TLS turned off, or the certificate check turned off: the secret would cross the network readable or to anyone.
    def self.redis_weakened?(current : Values, candidate : Values) : Bool
      tls = ->(v : Values) { on?(v["REDIS_TLS"]?, false) || redis_uri(v).try(&.scheme) == "rediss" }
      verify = ->(v : Values) { on?(v["REDIS_TLS_VERIFY"]?, true) }
      (tls.call(current) && !tls.call(candidate)) || (verify.call(current) && !verify.call(candidate))
    end

    NEVER_WEAKER = ->(_current : Values, _candidate : Values) { false }

    ROUTES = [
      Route.new("REDIS_PASS", ->(v : Values) { v.has_key?("REDIS_PASS") }, ->(v : Values) { redis_destination(v) },
        ->(c : Values, n : Values) { redis_weakened?(c, n) }),
      Route.new("REDIS_URL", ->(v : Values) { !redis_uri(v).try(&.password).nil? }, ->(v : Values) { redis_destination(v) },
        ->(c : Values, n : Values) { redis_weakened?(c, n) }),
      Route.new("SMTP_PASSWORD", ->(v : Values) { v.has_key?("SMTP_PASSWORD") },
        ->(v : Values) { [v["SMTP_HOST"]? || "smtp.example.com", v["SMTP_PORT"]? || "587", v["SMTP_USERNAME"]? || ""] }, NEVER_WEAKER,
        ->(v : Values) { !EmailService.ready?(v["SMTP_HOST"]?, v["SMTP_USERNAME"]?) }),
      Route.new("JOOBQUI_OIDC_CLIENT_SECRET", ->(v : Values) { v.has_key?("JOOBQUI_OIDC_CLIENT_SECRET") },
        ->(v : Values) { [v["JOOBQUI_OIDC_ISSUER"]? || "", v["JOOBQUI_OIDC_CLIENT_ID"]? || ""] }, NEVER_WEAKER,
        ->(v : Values) { v["JOOBQUI_OIDC_ISSUER"]?.try(&.strip.presence).nil? }),
      Route.new("JOOBQUI_SIEM_TOKEN", ->(v : Values) { v.has_key?("JOOBQUI_SIEM_TOKEN") },
        ->(v : Values) { [v["JOOBQUI_SIEM_URL"]? || ""] }, NEVER_WEAKER,
        ->(v : Values) { v["JOOBQUI_SIEM_URL"]?.try(&.strip.presence).nil? }),
    ]

    # The secrets *change* would send elsewhere, with what to tell the admin: *current* and *candidate* are the whole
    # configuration before and after; a secret the change itself sets or clears is the change's own.
    def self.problems(current : Values, candidate : Values, change : Hash(String, String?), locked : Proc(String, Bool)) : Hash(String, String)
      found = {} of String => String
      ROUTES.each do |route|
        next unless route.present.call(current)
        next if change.has_key?(route.secret)
        # Turning the feature off sends the secret nowhere (mail without a real host or user is not sent; no issuer
        # means no single sign-on), so it needs no secret.
        next if route.off.call(candidate)
        next if route.destination.call(current) == route.destination.call(candidate) && !route.weakened.call(current, candidate)
        found[route.secret] = if locked.call(route.secret)
                                "holds a secret set by the environment, which is only sent to its own server (and only as safely as before): to change where it goes, change it in the environment"
                              else
                                "must be entered again in the same change: a saved secret is only sent to its own server (and only as safely as before)"
                              end
      end
      found
    end
  end
end
