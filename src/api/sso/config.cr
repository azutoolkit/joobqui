require "json"
require "uri"

module JoobQUI::Api::Sso
  # The single sign-on settings are wrong (a missing value, a role map that cannot be read).
  class ConfigError < Exception
  end

  # Which groups at the identity provider mean which role: `admins=admin,ops=operator,*=viewer`. A person in several
  # mapped groups gets the highest of their roles; `*` is the role of everyone else; with neither, sign-in is refused.
  struct RoleMap
    getter groups : Hash(String, Role)
    getter fallback : Role?

    def initialize(@groups : Hash(String, Role) = {} of String => Role, @fallback : Role? = nil)
    end

    def self.parse(text : String?) : RoleMap
      groups = {} of String => Role
      fallback = nil.as(Role?)
      (text || "").split(',') do |entry|
        entry = entry.strip
        next if entry.empty?

        group, separator, name = entry.rpartition('=')
        group = group.strip
        role = Role.from_wire?(name)
        raise ConfigError.new("JOOBQUI_OIDC_ROLE_MAP: #{Api.clean(entry, 60).inspect} is not group=role with a role of viewer, operator or admin") if separator.empty? || group.empty? || role.nil?

        if group == "*"
          fallback = role
        else
          groups[group] = role
        end
      end
      new(groups, fallback)
    end

    # The role for the groups a person belongs to, or nil when none is mapped and there is no fallback.
    def role_for(member_of : Array(String)) : Role?
      best = nil.as(Role?)
      member_of.each do |group|
        role = @groups[group]? || next
        best = role if best.nil? || role.value > best.value
      end
      best || @fallback
    end

    def empty? : Bool
      @groups.empty? && @fallback.nil?
    end
  end

  # Single sign-on through OpenID Connect, configured by the environment (`from_env`). With no issuer set it is off.
  class Config
    DEFAULT_SCOPES = "openid email profile"

    getter issuer : String
    getter client_id : String
    getter client_secret : String
    getter scopes : String
    getter groups_claim : String
    getter role_map : RoleMap
    getter allowed_domains : Array(String)
    getter? auto_create : Bool
    getter? link_by_email : Bool
    getter? only : Bool
    getter? allow_private : Bool
    getter public_url : String
    getter name : String

    def initialize(@issuer : String, @client_id : String, @client_secret : String, @public_url : String,
                   @role_map : RoleMap = RoleMap.new, @scopes : String = DEFAULT_SCOPES, @groups_claim : String = "groups",
                   @allowed_domains : Array(String) = [] of String, @auto_create : Bool = true, @link_by_email : Bool = false,
                   @only : Bool = false, @allow_private : Bool = false, @name : String = "Single sign-on", @callback_path : String = "/api/v1/auth/oidc/callback")
    end

    def self.truthy?(value : String?, default : Bool) : Bool
      case value.try(&.strip.downcase)
      when "true", "1", "yes", "on"  then true
      when "false", "0", "no", "off" then false
      else                                default
      end
    end

    # nil when `JOOBQUI_OIDC_ISSUER` is not set (single sign-on is off). Raises `ConfigError` when it is set and the rest
    # is not usable, so a typo stops the start instead of leaving a sign-in button that cannot work.
    def self.from_env(env = ENV) : Config?
      issuer = env["JOOBQUI_OIDC_ISSUER"]?.try(&.strip.presence) || return
      client_id = env["JOOBQUI_OIDC_CLIENT_ID"]?.try(&.strip.presence) || raise ConfigError.new("JOOBQUI_OIDC_CLIENT_ID is required when JOOBQUI_OIDC_ISSUER is set")
      secret = env["JOOBQUI_OIDC_CLIENT_SECRET"]?.try(&.strip.presence) || raise ConfigError.new("JOOBQUI_OIDC_CLIENT_SECRET is required when JOOBQUI_OIDC_ISSUER is set")
      public_url = env["JOOBQUI_PUBLIC_URL"]?.try(&.strip.presence) || raise ConfigError.new("JOOBQUI_PUBLIC_URL is required for single sign-on: it is the address people reach the console at, and the redirect URI is built from it")
      domains = (env["JOOBQUI_OIDC_ALLOWED_DOMAINS"]? || "").split(',').map { |domain| domain.strip.downcase.lstrip('@') }.reject(&.empty?)
      new(issuer, client_id, secret, public_url,
        role_map: RoleMap.parse(env["JOOBQUI_OIDC_ROLE_MAP"]?),
        scopes: env["JOOBQUI_OIDC_SCOPES"]?.try(&.strip.presence) || DEFAULT_SCOPES,
        groups_claim: env["JOOBQUI_OIDC_GROUPS_CLAIM"]?.try(&.strip.presence) || "groups",
        allowed_domains: domains,
        auto_create: truthy?(env["JOOBQUI_OIDC_AUTO_CREATE"]?, true),
        link_by_email: truthy?(env["JOOBQUI_OIDC_LINK_BY_EMAIL"]?, false),
        only: truthy?(env["JOOBQUI_OIDC_ONLY"]?, false),
        allow_private: truthy?(env["JOOBQUI_OIDC_ALLOW_PRIVATE_HOSTS"]?, false),
        name: env["JOOBQUI_OIDC_NAME"]?.try { |text| Api.clean(text.strip, 40) }.presence || "Single sign-on").validate!
    end

    # The provider's issuer is compared as text with this one, so it must be exact. Both addresses must be https (the
    # provider's own addresses are checked by `Egress`), unless the development flag allows plain http.
    def validate! : self
      issuer_uri = URI.parse(@issuer)
      raise ConfigError.new("JOOBQUI_OIDC_ISSUER must be an https URL") unless issuer_uri.host && (issuer_uri.scheme == "https" || (@allow_private && issuer_uri.scheme == "http"))
      raise ConfigError.new("JOOBQUI_OIDC_ISSUER must not carry a query or fragment") if issuer_uri.query || issuer_uri.fragment

      public = URI.parse(@public_url)
      raise ConfigError.new("JOOBQUI_PUBLIC_URL must be an https URL") unless public.host && (public.scheme == "https" || (@allow_private && public.scheme == "http"))
      raise ConfigError.new("JOOBQUI_OIDC_SCOPES must include openid") unless @scopes.split.includes?("openid")

      self
    rescue URI::Error
      raise ConfigError.new("JOOBQUI_OIDC_ISSUER and JOOBQUI_PUBLIC_URL must be valid URLs")
    end

    def redirect_uri : String
      "#{@public_url.rstrip('/')}#{@callback_path}"
    end

    # Whether the cookie that ties a flow to the browser that began it must be marked Secure.
    def secure_cookie? : Bool
      @public_url.starts_with?("https://")
    end

    def domain_allowed?(email : String) : Bool
      return true if @allowed_domains.empty?

      @allowed_domains.includes?(email.rpartition('@').last.downcase)
    end

    def info : Info
      Info.new(true, @name, @only)
    end
  end

  # What the console is told in `GET /capabilities`: whether to show the button, what to call it, and whether local
  # password sign-in is closed to everyone but admins.
  record Info, enabled : Bool, name : String, only : Bool do
    include JSON::Serializable

    def self.off : Info
      new(false, "", false)
    end
  end
end
